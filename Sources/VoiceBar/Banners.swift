import AppKit
import OSLog
@preconcurrency import ApplicationServices

@MainActor
final class Banners: NSObject {
  static let bundleID = "com.apple.notificationcenterui"
  let emit: (Signal)->Void
  private var timer: Timer?
  private var pid:pid_t = 0
  private let debug = Logger(subsystem:"local.voicebar.VoiceBar",category:"Layout")
  private var lastWindows = Set<UInt32>()
  private var lastItems = [AXUIElement]()
  private var target: AXUIElement?
  private var localized = "From iPhone"
  init(emit:@escaping(Signal)->Void) {self.emit=emit}
  func start() {
    guard timer == nil else {return}
    let nc=NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.didLaunchApplicationNotification,NSWorkspace.didTerminateApplicationNotification] {
      nc.addObserver(self,selector:#selector(workspace),name:name,object:nil)
    }
    if let app=NSRunningApplication.runningApplications(withBundleIdentifier:Self.bundleID).first {attach(app)}
  }
  @objc private func workspace(_ n:Notification) {
    guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {return}
    if n.name == NSWorkspace.didTerminateApplicationNotification {
      if app.processIdentifier == pid {detach()}
    } else if app.bundleIdentifier == Self.bundleID {attach(app)}
  }
  func stop() {
    NSWorkspace.shared.notificationCenter.removeObserver(self)
    detach()
  }
  private func detach() {
    timer?.invalidate()
    timer=nil; target=nil; pid=0; lastWindows=[]; lastItems=[]
  }
  private func attach(_ app:NSRunningApplication) {
    guard let url=app.bundleURL,url.path == "/System/Library/CoreServices/NotificationCenter.app",
          app.bundleIdentifier == Self.bundleID, !app.isTerminated else {return}
    detach()
    pid=app.processIdentifier
    localized=Bundle(url:url)?.localizedString(forKey:"From iPhone",value:nil,table:nil) ?? "From iPhone"
    let element=AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(element,0.08)
    target=element
    scan(initial:true)
    let source=Timer(timeInterval:1.1,repeats:true) { [weak self] _ in
      MainActor.assumeIsolated { self?.scan(initial:false) }
    }
    source.tolerance=0.18
    RunLoop.main.add(source,forMode:.common)
    timer=source
  }
  private func scan(initial:Bool) {
    guard let target, Subscriptions.locked() == false,
          let windows=CGWindowListCopyWindowInfo(.optionOnScreenOnly,kCGNullWindowID) as? [[String:Any]] else {return}
    var current=Set<UInt32>()
    for entry in windows where entry[kCGWindowOwnerPID as String] as? Int32 == pid {
      guard entry[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.mainMenuWindow)) - 1,
        let id=entry[kCGWindowNumber as String] as? UInt32 else {continue}
      current.insert(id)
    }
    let newWindow = !current.subtracting(lastWindows).isEmpty
    lastWindows=current
    guard !current.isEmpty else {lastItems=[];return}
    if #available(macOS 27.3,*) {
      let options=[kAXTrustedCheckOptionTargetBundleIdentifier as String: Self.bundleID]
      if !AXIsProcessTrustedWithOptions(options as CFDictionary) {stop();emit(.needsAccess);return}
    }
    let nodes=candidates(target) ?? []
    let fresh=nodes.filter { node in !lastItems.contains {CFEqual($0,node)} }
    lastItems=nodes
    guard !initial, newWindow || !fresh.isEmpty else {return}
    let phone = fresh.contains(where:{ isPhone($0) }) || (nodes.isEmpty && isPhone(target))
    debug.debug("banner geometry matched")
    emit(phone ? .phone : .desktop)
  }
  // NotificationCenter can host several banners inside one display-sized window.
  private func candidates(_ app: AXUIElement) -> [AXUIElement]? {
    guard let roots=windows(app) else {
      debug.debug("windows unavailable")
      return nil
    }
    var result=[AXUIElement]()
    var queue=Array(roots.prefix(12))
    var index=0
    while index<queue.count {
      let node=queue[index]; index+=1
      let size=dimensions(node)

      if (220...650).contains(size.width) && (36...440).contains(size.height) {
        result.append(node)
        continue
      }
      if let children=attribute(node,kAXChildrenAttribute) as? [AXUIElement] {
        queue.append(contentsOf:children.prefix(48-queue.count))
      }
    }
    return result
  }
  private func attribute(_ e:AXUIElement,_ name:String) -> CFTypeRef? {
    var value:CFTypeRef?
    guard AXUIElementCopyAttributeValue(e,name as CFString,&value) == .success else {return nil}
    return value
  }
  private func windows(_ app:AXUIElement) -> [AXUIElement]? {
    (attribute(app,kAXWindowsAttribute) as? [AXUIElement]) ?? (attribute(app,kAXChildrenAttribute) as? [AXUIElement])
  }
  private func dimensions(_ e:AXUIElement) -> CGSize {
    guard let raw = attribute(e,kAXSizeAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else {return .zero}
    var size = CGSize.zero
    guard AXValueGetValue(raw as! AXValue,.cgSize,&size) else {return .zero}
    return size
  }
  private func isPhone(_ window:AXUIElement) -> Bool {
    // Inspect a bounded number of structural labels, never AXValue, static text or user actions.
    var queue = [window]
    var index=0
    while index < queue.count && index < 48 {
      let node=queue[index]; index+=1
      guard let role = attribute(node,kAXRoleAttribute) as? String, role != kAXStaticTextRole, role != kAXTextFieldRole else {continue}
      if let label=attribute(node,kAXDescriptionAttribute) as? String,
        BannerKind.fromPhone(label,marker:localized) {return true}
      if let id=attribute(node,kAXIdentifierAttribute) as? String, id.lowercased().contains("fromiphone") {return true}
      if let children = attribute(node,kAXChildrenAttribute) as? [AXUIElement] {queue.append(contentsOf:children.prefix(48-queue.count))}
    }
    return false
  }
}
