import AppKit
import DiskArbitration
import IOKit.ps
import Security

extension Identity {
  static func read(_ url: URL) throws -> Identity {
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    var code: SecStaticCode?
    var rule: SecRequirement?
    var bytes: CFData?
    let flags = SecCSFlags()
    guard let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier,
      SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == 0, let code,
      SecStaticCodeCheckValidity(code, flags, nil) == 0,
      SecCodeCopyDesignatedRequirement(code, flags, &rule) == 0, let rule,
      SecRequirementCopyData(rule, flags, &bytes) == 0, let data = bytes as Data?
    else { throw Failure("无法核验所选应用签名") }
    return Identity(id: id, requirement: data)
  }
  func matches(_ pid: pid_t) -> Bool {
    var code: SecCode?
    var rule: SecRequirement?
    let flags = SecCSFlags()
    let attrs = [kSecGuestAttributePid as String: pid] as CFDictionary
    return SecRequirementCreateWithData(requirement as CFData, flags, &rule) == 0 && rule != nil
      && SecCodeCopyGuestWithAttributes(nil, attrs, flags, &code) == 0 && code != nil
      && SecCodeCheckValidity(code!, flags, rule) == 0
  }
}

@MainActor
final class Watch: NSObject {
  let center = NSWorkspace.shared.notificationCenter
  var send: (Event, String) -> Void = { _, _ in }
  var protect: (Bool) -> Void = { _ in }
  var wake: () -> Void = {}
  var problem: (String) -> Void = { _ in }
  private var policy = Policy()
  private struct Instance {
    let id: String
    let date: Date
    let valid: Bool
  }
  private var apps = [pid_t: Instance]()
  private var candidates = [String: Date]()
  private var power = Power()
  private var source: CFRunLoopSource?
  private var disks = [URL: String]()
  private var session: DASession?
  private var pending = [String: Task<Void, Never>]()
  private var meetings: [Identity] { policy.avoid ? policy.meetings : [] }
  private var selected: [Identity] {
    policy.enabled.isDisjoint(with: [.launch, .quit]) ? [] : policy.apps
  }
  func stop() {
    center.removeObserver(self)
    if let source { CFRunLoopSourceInvalidate(source) }
    source = nil
    power = Power()
    apps.removeAll()
    candidates.removeAll()
    session = nil
    disks.removeAll()
    pending.values.forEach { $0.cancel() }
    pending.removeAll()
  }
  func start(_ p: Policy) {
    stop()
    policy = p
    let ws = NSWorkspace.self
    func listen(_ name: Notification.Name) {
      center.addObserver(self, selector: #selector(receive), name: name, object: nil)
    }
    let monitor = !meetings.isEmpty || !selected.isEmpty
    if monitor {
      listen(ws.didLaunchApplicationNotification)
      listen(ws.didTerminateApplicationNotification)
      if p.foreground && p.enabled.contains(.launch) {
        listen(ws.didActivateApplicationNotification)
      }
      for app in NSWorkspace.shared.runningApplications { add(app, baseline: true) }
    }
    checkMeetings()
    if p.enabled.contains(.dark) { listen(ws.screensDidSleepNotification) }
    if p.enabled.contains(.light) { listen(ws.screensDidWakeNotification) }
    if !p.enabled.isDisjoint(with: [.ac, .battery, .low, .critical]) {
      source = IOPSNotificationCreateRunLoopSource(
        { context in
          guard let context else { return }
          MainActor.assumeIsolated {
            Unmanaged<Watch>.fromOpaque(context).takeUnretainedValue().sample()
          }
        }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
      if let source {
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        sample()
      } else {
        problem("电源订阅不可用")
      }
    }
    if !p.enabled.isDisjoint(with: [.mount, .remove]) {
      session = DASessionCreate(nil)
      if session == nil { problem("磁盘分类不可用") }
      listen(ws.didMountNotification)
      listen(ws.didUnmountNotification)
      for url in FileManager.default.mountedVolumeURLs(
        includingResourceValuesForKeys: nil, options: .skipHiddenVolumes) ?? []
      {
        disks[url] = classify(url)
      }
    }
    if monitor || !p.enabled.isEmpty {
      listen(ws.willSleepNotification)
      listen(ws.didWakeNotification)
    }
  }
  private func checkMeetings() {
    protect(apps.values.contains { instance in meetings.contains { $0.id == instance.id } })
  }
  private func add(_ app: NSRunningApplication, baseline: Bool) {
    guard let id = app.bundleIdentifier,
      let identity = (meetings + selected).first(where: { $0.id == id }),
      app.processIdentifier > 0, !app.isTerminated
    else { return }
    let meeting = meetings.contains(identity)
    let valid = app.activationPolicy == .regular && identity.matches(app.processIdentifier)
    if !valid { problem("无法核验运行身份 " + id) }
    guard meeting || valid else { return }
    guard let date = app.launchDate else {
      if meeting { protect(true) }
      return
    }
    let first = !apps.values.contains { $0.id == id && $0.valid }
    apps[app.processIdentifier] = Instance(id: id, date: date, valid: valid)
    guard !baseline else { return }
    checkMeetings()
    guard first, valid, selected.contains(identity), !meeting else { return }
    if policy.foreground && !app.isActive {
      candidates[id] = date
    } else if !policy.foreground || Date().timeIntervalSince(date) <= 5 {
      send(.launch, id)
    }
  }
  @objc private func receive(_ n: Notification) {
    if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
      let pid = app.processIdentifier
      if n.name == NSWorkspace.didLaunchApplicationNotification {
        add(app, baseline: false)
        return
      }
      guard let old = apps[pid], app.launchDate == nil || old.date == app.launchDate else { return }
      if n.name == NSWorkspace.didActivateApplicationNotification {
        if candidates.removeValue(forKey: old.id) == old.date,
          Date().timeIntervalSince(old.date) <= 5
        {
          send(.launch, old.id)
        }
        return
      }
      guard n.name == NSWorkspace.didTerminateApplicationNotification else { return }
      apps[pid] = nil
      checkMeetings()
      if old.valid && selected.contains(where: { $0.id == old.id })
        && !meetings.contains(where: { $0.id == old.id })
        && !apps.values.contains(where: { $0.id == old.id && $0.valid })
      {
        candidates[old.id] = nil
        send(.quit, old.id)
      }
      return
    }
    switch n.name {
    case NSWorkspace.willSleepNotification: send(.sleep, "")
    case NSWorkspace.didWakeNotification: wake()
    case NSWorkspace.screensDidSleepNotification: send(.dark, "")
    case NSWorkspace.screensDidWakeNotification: send(.light, "")
    case NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification:
      guard let url = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
      let mount = n.name == NSWorkspace.didMountNotification
      if mount { disks[url] = classify(url) }
      guard let key = disks[url] else { return }
      if !mount { disks[url] = nil }
      pending[key]?.cancel()
      pending[key] = Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(800))
        guard !Task.isCancelled else { return }
        self?.pending[key] = nil
        self?.send(mount ? .mount : .remove, key)
      }
    default: break
    }
  }
  private func classify(_ url: URL) -> String? {
    guard let session, let disk = DADiskCreateFromVolumePath(nil, session, url as CFURL),
      let d = DADiskCopyDescription(disk) as? [String: Any],
      d[kDADiskDescriptionDeviceInternalKey as String] as? Bool == false,
      d[kDADiskDescriptionVolumeNetworkKey as String] as? Bool != true,
      let proto = d[kDADiskDescriptionDeviceProtocolKey as String] as? String,
      ["USB", "Thunderbolt", "Secure Digital", "FireWire"].contains(proto),
      let whole = DADiskCopyWholeDisk(disk), let bsd = DADiskGetBSDName(whole)
    else { return nil }
    return String(cString: bsd)
  }
  static func snapshot() -> (Bool, Int)? {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
    else { return nil }
    for item in list {
      guard
        let d = IOPSGetPowerSourceDescription(info, item)?.takeUnretainedValue() as? [String: Any],
        d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
        let state = d[kIOPSPowerSourceStateKey] as? String,
        [kIOPSACPowerValue, kIOPSBatteryPowerValue].contains(state),
        let current = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int,
        max > 0
      else { continue }
      return (state == kIOPSACPowerValue, current * 100 / max)
    }
    return nil
  }
  private func sample() {
    guard let (ac, level) = Self.snapshot() else {
      power = Power()
      problem("电量不可用")
      return
    }
    for event in power.update(ac: ac, level: level) { send(event, "") }
  }
}
