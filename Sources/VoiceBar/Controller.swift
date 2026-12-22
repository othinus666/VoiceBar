import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class Controller: ObservableObject {
  let library = Library(), watch = Watch(), speaker = Speaker(), route = RouteMonitor()
  private let subscriptions = Subscriptions()
  @Published var accessPending = false
  private var authorizationCheck: Task<Void, Never>?
  @Published var requestedAccess = false
  func showAccessSettings() {
    if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"),
      NSWorkspace.shared.open(url) { return }
    message = "隐私与安全性 → 系统与App保护覆盖 → VoiceBar"
  }
  @available(macOS 27.3, *)
  func requestBanners() {
    guard accessPending, !blockedByUser else { return }
    authorizationCheck?.cancel()
    requestedAccess = true
    subscriptions.connect(prompt: true)
    authorizationCheck = Task { [weak self] in
      for _ in 0..<20 {
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled, let self, accessPending else { return }
        retryAccess()
      }
    }
  }
  func retryAccess() {
    if accessPending && !blockedByUser { subscriptions.connect() }
  }
  private var blockedByUser: Bool { policy.paused || policy.presenting }
  @Published var policy = Policy()
  @Published var packs: [Pack] = []
  @Published var draft: Draft?
  @Published var creating = false
  @Published var proposedName = ""
  var characterName: String { Pack.cleanName(proposedName) }
  func startCreation() {
    guard !busy, draft == nil else { return }
    editing = nil
    proposedName = ""
    message = ""
    creating = true
  }
  func cancelCreation() {
    creating = false
    proposedName = ""
  }
  @Published var deleting: Pack?
  @Published var clearing = false
  @Published var busy = false
  @Published var meeting = false
  @Published var stable = false
  @Published var output = Output()
  @Published var choices: [Output] = []
  @Published var defaultDevice: UInt32 = 0
  private let choiceMonitor = RouteMonitor()
  private var reloadTask: Task<Void, Never>?
  var pickerOrigin = 3
  func showHeadphones() {
    pickerOrigin = page
    page = 5
  }
  func closeChoices() {
    reloadTask?.cancel()
    choiceMonitor.stop()
    choices = []
  }
  func reloadChoices() {
    reloadTask?.cancel()
    let current = Output.current()
    let list = Output.available()
    defaultDevice = current.device
    choices = list
    _ = choiceMonitor.start(current, others: list.filter { $0.device != current.device }) {
      [weak self] in
      guard let self else { return }
      self.reloadTask?.cancel()
      self.reloadTask = Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(350))
        if !Task.isCancelled { self?.reloadChoices() }
      }
    }
  }
  func approve(_ device: Output, allowed: Bool) {
    if allowed {
      guard device.headphones, !device.uid.isEmpty, Output.available().contains(device) else {
        message = "设备已变化，请重新选择耳机"
        reloadChoices()
        return
      }
      policy.headphones.insert(device.uid)
    } else {
      policy.headphones.remove(device.uid)
    }
    configure()
  }
  @Published var message = ""
  @Published var recent = ""
  @Published var page = -1
  @Published var editing: Event?
  @Published var login = SMAppService.mainApp.status
  var changed: () -> Void = {}
  var reopen: () -> Void = {}
  private var sleeping = false
  private var volumeDirty = false
  private var router = Router()
  private var restore: Task<Void, Never>?
  var pack: Pack? { packs.first { $0.id == policy.selected } }
  var blocked: Bool {
    sleeping || policy.paused || policy.presenting || meeting || !stable
      || (policy.strict && (!output.headphones || !policy.headphones.contains(output.uid)))
  }
  var status: String {
    if policy.paused { return "已暂停" }
    if policy.presenting { return "演示模式" }
    if meeting { return "会议避让" }
    if pack == nil { return packs.isEmpty ? "暂无角色" : "未选择" }
    if !stable { return "输出未就绪" }
    if blocked { return "耳机保护中" }
    return policy.enabled.isEmpty ? "监听已关闭" : "运行中"
  }
  init() {
    watch.send = { [weak self] e, id in
      guard let self else { return }
      if e == .sleep { speaker.stop() }
      play(Request(event: e, entity: id))
      if e == .sleep { sleeping = true }
    }
    subscriptions.send = watch.send
    subscriptions.access = { [weak self] in
      self?.accessPending = $0
      if !$0 { self?.requestedAccess = false }
    }
    subscriptions.problem = { [weak self] in self?.message = $0 }
    watch.protect = { [weak self] on in
      guard let self, meeting != on else { return }
      meeting = on
      resetRoute()
    }
    watch.problem = { [weak self] in self?.message = $0 }
    watch.wake = { [weak self] in self?.configure(save: false, delay: true) }
    speaker.finish = { [weak self] in
      guard let self, let request = speaker.pending else { return }
      speaker.pending = nil
      if request.time.duration(to: .now) < .seconds(3) { play(request) }
    }
    do {
      try library.prepare()
      packs = try library.read()
      if FileManager.default.fileExists(atPath: library.settings.path) {
        policy = try JSONDecoder().decode(Policy.self, from: Data(contentsOf: library.settings))
      }
      configure(save: false)
      play(Request(event: .welcome, entity: ""))
    } catch { message = error.localizedDescription }
  }
  func persist() {
    do {
      try JSONEncoder().encode(policy).write(to: library.settings, options: .atomic)
      volumeDirty = false
    } catch { message = error.localizedDescription }
  }
  func adjustVolume() {
    speaker.player?.volume = Float(policy.volume)
    volumeDirty = true
  }
  func persistVolumeIfNeeded() {
    if volumeDirty { persist() }
  }
  func stop() {
    sleeping = false
    restore?.cancel()
    speaker.stop()
    authorizationCheck?.cancel()
    subscriptions.stop()
    watch.stop()
    route.stop()
    stable = false
  }
  func setGroup(_ group: Int, hasBattery: Bool, enabled: Bool) {
    var next = policy
    next.setGroup(group, hasBattery: hasBattery, enabled: enabled)
    guard next.enabled != policy.enabled else { return }
    policy = next
    configure()
  }
  func configure(save: Bool = true, delay: Bool = false) {
    stop()
    if save { persist() }
    if policy.enabled.isDisjoint(with:[.notice,.phone]) { accessPending = false }
    if pack != nil && !policy.paused && !policy.presenting {
      watch.start(policy)
      subscriptions.start(policy)
      if delay || meeting { resetRoute() } else { refresh() }
    } else {
      accessPending = false
      meeting = false
    }
    changed()
  }
  func resetRoute() {
    speaker.stop()
    route.stop()
    stable = false
    changed()
    restore?.cancel()
    guard !meeting else { return }
    restore = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(400))
      if !Task.isCancelled { self?.refresh() }
    }
  }
  func refresh() {
    output = Output.current()
    stable = route.start(output) { [weak self] in self?.resetRoute() } && !output.uid.isEmpty
    if !stable { message = "无法验证输出，已静音" }
    changed()
  }
  func play(_ request: Request) {
    let event = request.event
    let manual = request.preview != nil
    guard let pack, !blocked else {
      if manual { message = "试听已阻止 · " + status }
      return
    }
    guard manual || router.allowed(event, request.entity, policy) else { return }
    if !manual && [.notice,.phone,.taskFailure].contains(event) && Subscriptions.locked() == true { return }
    if policy.avoid && !policy.meetings.isEmpty
      && NSWorkspace.shared.runningApplications.contains(where: { running in
        policy.meetings.contains { $0.id == running.bundleIdentifier } && !running.isTerminated
      })
    {
      speaker.stop()
      return
    }
    guard Output.current() == output else {
      resetRoute()
      return
    }
    if speaker.player != nil && !manual && event != .critical {
      speaker.pending = request
      return
    }
    guard let path = request.preview ?? router.pick(event, pack.paths(event)),
      pack.labels[path] != nil
    else {
      recent = event.title + " · 未绑定"
      return
    }
    if !manual, event != .critical, let last = router.times[path],
      last.duration(to: .now) < .milliseconds(1500)
    {
      return
    }
    speaker.stop()
    do {
      try speaker.play(
        library.folder(pack.id).appending(path: path), volume: policy.volume,
        output: output, strict: policy.strict)
      if !manual { router.played(event, request.entity, path) }
      recent = (manual ? "试听" : event.title) + " · " + pack.displayName
    } catch { message = error.localizedDescription }
  }
  func select(_ id: UUID?) {
    policy.selected = id
    router = Router()
    message = ""
    recent = ""
    editing = nil
    configure()
  }
  func update(_ value: Pack) {
    guard let index = packs.firstIndex(where: { $0.id == value.id }) else { return }
    do {
      try library.save(value)
      packs[index] = value
      speaker.stop()
      router = Router()
    } catch { message = error.localizedDescription }
  }
  func remove(_ id: UUID) {
    speaker.stop()
    do {
      try FileManager.default.removeItem(at: library.folder(id))
      packs.removeAll { $0.id == id }
      if id == policy.selected { select(nil) }
    } catch { message = error.localizedDescription }
  }
  func export(_ pack: Pack) {
    guard !busy, draft == nil else { return }
    let panel = NSSavePanel()
    panel.prompt = "导出"
    panel.message = "导出「" + pack.displayName + "」的角色配置与语音包"
    panel.allowedContentTypes = [.zip]
    panel.canCreateDirectories = true
    panel.nameFieldStringValue = PackArchive.safeFileName(pack.displayName) + ".zip"
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK, let destination = panel.url else {
      reopen()
      return
    }
    busy = true
    reopen()
    let library = library
    Task {
      defer { busy = false }
      do {
        try await Task.detached(priority: .userInitiated) {
          try PackArchive.export(pack, from: library, to: destination)
        }.value
        message = "已导出「" + pack.displayName + "」"
      } catch {
        message = error.localizedDescription
        play(Request(event: .error, entity: ""))
      }
    }
  }
  func choose(meetingList: Bool? = nil) {
    guard !busy, draft == nil else { return }
    let name = creating ? characterName : nil
    guard name?.isEmpty != true else { return }
    let panel = NSOpenPanel()
    if meetingList == nil {
      panel.prompt = creating ? "导入语音" : "导入角色"
      panel.message =
        creating ? "为「" + characterName + "」选择语音文件、文件夹或 ZIP 角色包" : "选择角色文件夹或 ZIP 角色包"
      panel.canChooseFiles = true
    }
    panel.resolvesAliases = false
    panel.canChooseDirectories = meetingList == nil
    panel.allowsMultipleSelection = creating
    panel.allowedContentTypes =
      meetingList == nil ? (creating ? [.folder, .wav, .aiff, .zip] : [.folder, .zip]) : [.applicationBundle]
    NSApp.activate(ignoringOtherApps: true)
    guard panel.runModal() == .OK, let first = panel.url else {
      reopen()
      return
    }
    let urls = panel.urls
    busy = true
    reopen()
    Task {
      defer { busy = false }
      do {
        if let meetingList {
          let identity = try await Task.detached { try Identity.read(first) }.value
          if meetingList {
            policy.meetings.removeAll { $0.id == identity.id }
            policy.meetings.append(identity)
          } else {
            policy.apps.removeAll { $0.id == identity.id }
            policy.apps.append(identity)
          }
          configure()
        } else {
          let library = library
          let fallbackName =
            first.pathExtension.lowercased() == "zip"
            ? first.deletingPathExtension().lastPathComponent : first.lastPathComponent
          draft = try await Task.detached(priority: .userInitiated) {
            try Importer(library, name: fallbackName).run(urls, characterName: name)
          }.value
          if draft?.notes.isEmpty == false { play(Request(event: .warning, entity: "")) }
        }
      } catch {
        message = error.localizedDescription
        play(Request(event: .error, entity: ""))
      }
    }
  }
  func commit(_ accept: Bool) {
    guard var draft else { return }
    do {
      if accept {
        draft.pack.displayName = Pack.cleanName(draft.pack.displayName)
        guard !draft.pack.displayName.isEmpty else { throw Failure("请输入角色名称") }
        try library.save(draft.pack, stage: draft.stage)
        packs.append(draft.pack)
        cancelCreation()
        select(draft.pack.id)
        page = -1
      } else {
        try FileManager.default.removeItem(at: draft.stage)
      }
      self.draft = nil
    } catch { message = error.localizedDescription }
  }
  func loginItem(_ enabled: Bool) async throws {
    defer { login = SMAppService.mainApp.status }
    if enabled {
      try SMAppService.mainApp.register()
    } else {
      try await SMAppService.mainApp.unregister()
    }
  }
  func clear() {
    guard !busy else { return }
    busy = true
    policy.paused = true
    stop()
    Task {
      defer { busy = false }
      do {
        if [.enabled, .requiresApproval].contains(SMAppService.mainApp.status) {
          try await loginItem(false)
        }
        guard [.notRegistered, .notFound].contains(SMAppService.mainApp.status) else {
          throw Failure("登录项未注销，请重试")
        }
        try library.clear()
        cancelCreation()
        packs = []
        draft = nil
        policy = Policy()
        volumeDirty = false
        router = Router()
        message = "已清除角色和偏好"
        recent = ""
        page = -1
        changed()
      } catch { message = error.localizedDescription }
    }
  }
}
