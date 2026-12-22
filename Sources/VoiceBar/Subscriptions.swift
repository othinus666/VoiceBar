import OSLog
import AppKit
@preconcurrency import ApplicationServices

private final class Sink: NSObject, LocalObserverSink, @unchecked Sendable {
  let handler: @MainActor @Sendable (Signal) -> Void
  init(_ handler: @escaping @MainActor @Sendable (Signal) -> Void) { self.handler = handler }
  func received(_ value:Int) {
    guard let signal = Signal(rawValue:value) else { return }
    Task { @MainActor in handler(signal) }
  }
}

@MainActor
final class Subscriptions: NSObject {
  var send: (Event,String)->Void = {_,_ in}
  var access: (Bool)->Void = {_ in}
  var problem: (String)->Void = {_ in}
  private var observer:Banners?
  private var connection:NSXPCConnection?
  private var token = 0
  private var locks = LockState()
  private var retry:Task<Void,Never>?
  private var config = Policy()
  private static let lockNames = ["com.apple.screenIsLocked","com.apple.screenIsUnlocked"]
  static func locked() -> Bool? {
    guard let info = CGSessionCopyCurrentDictionary() as? [String:Any],
          info[kCGSessionOnConsoleKey as String] as? Bool == true,
          info[kCGSessionLoginDoneKey as String] as? Bool == true else { return nil }
    return info["CGSSessionScreenIsLocked"] as? Bool ?? false
  }
  func stop() {
    token += 1
    DistributedNotificationCenter.default().removeObserver(self)
    retry?.cancel()
    retry = nil
    observer?.stop()
    observer=nil
    connection?.invalidate()
    connection = nil
    locks = LockState()
  }
  func start(_ p:Policy) {
    stop()
    config = p
    if !p.enabled.isDisjoint(with:[.lock,.unlock]) {
      locks.last = Self.locked()
      for name in Self.lockNames {
        DistributedNotificationCenter.default().addObserver(self,selector:#selector(hint),name:Notification.Name(name),object:nil,suspensionBehavior:.deliverImmediately)
      }
    }
    connect()
  }
  @objc private func hint(_ notification: Notification) {
    // Distributed notifications only wake the check. Never trust the name or userInfo.
    retry?.cancel()
    verify()
    retry = Task { [weak self] in
      try? await Task.sleep(for:.milliseconds(350))
      if !Task.isCancelled {self?.verify()}
    }
  }
  private func verify() {
    if let locked = locks.transition(Self.locked()) {
      send(locked ? .lock : .unlock,"")
    }
  }
  private func classifyBanner(hintPhone: Bool) {
    guard let connection else { return }
    let ticket = token
    let start = ContinuousClock.now
    let proxy = connection.remoteObjectProxy as? LocalObserverControl
    proxy?.checkForwarding { @Sendable [weak self] result in
      Task { @MainActor in
        guard let self, self.token == ticket, start.duration(to: .now) < .seconds(4.0), Self.locked() == false else { return }
        Logger(subsystem: "local.voicebar.VoiceBar", category: "Layout").debug("source status \(result, privacy: .public)")
        guard let resolved = BannerKind.classify(result, hintPhone: hintPhone) else { return }
        self.send(resolved == .phone ? .phone : .notice, "")
      }
    }
  }
  private static func bannerTrusted(prompt: Bool) -> Bool {
    if #available(macOS 27.3, *) {
      let options: [String: Any] = [
        kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt,
        kAXTrustedCheckOptionTargetBundleIdentifier as String: Banners.bundleID
      ]
      return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
    return AXIsProcessTrusted()
  }
  func connect(prompt: Bool = false) {
    let banners = !config.enabled.isDisjoint(with:[.notice,.phone])
    let tasks = config.enabled.contains(.taskFailure)
    guard banners || tasks else {return}
    let granted = !banners || Self.bannerTrusted(prompt: prompt)
    self.access(banners && !granted)
    let observe = banners && granted
    guard observe || tasks else { return }
    let ticket = token
    if connection == nil {
      let path = Bundle.main.bundleURL.appending(path:"Contents/XPCServices/Observer.xpc")
      guard let requirement = Bridge.requirement(for:path,identifier:Bridge.service) else {
        problem("请从应用程序目录打开 VoiceBar"); return
      }
      let conn = NSXPCConnection(serviceName:Bridge.service)
      conn.setCodeSigningRequirement(requirement)
      conn.remoteObjectInterface = NSXPCInterface(with:LocalObserverControl.self)
      conn.exportedInterface = NSXPCInterface(with:LocalObserverSink.self)
      conn.exportedObject = Sink { [weak self] signal in
        guard let self,self.token == ticket,signal == .task else {return}
        self.send(.taskFailure,"")
      }
      conn.interruptionHandler = { @Sendable [weak self] in
        Task { @MainActor in
          guard let self,self.token == ticket else {return}
          self.connection?.invalidate()
          self.connection = nil
          self.token += 1
          let next = self.token
          try? await Task.sleep(for:.seconds(2))
          if self.token == next { self.connect() }
        }
      }
      connection = conn
      conn.resume()
    }
    let proxy = connection?.remoteObjectProxyWithErrorHandler { @Sendable [weak self] error in
      Task { @MainActor in
        guard let self,self.token == ticket else {return}
        #if INTEGRATION
        self.problem(error.localizedDescription)
        #else
        self.problem("事件服务连接失败，请重新开启事件")
        #endif
      }
    } as? LocalObserverControl
    proxy?.start(observe, tasks: tasks, prompt: false) { @Sendable [weak self] state in
      Task { @MainActor in
        guard let self,self.token == ticket else {return}
        if state & 2 != 0 {self.problem("请重新连接 VS Code 扩展")}
        if observe && self.observer == nil {
          let monitor=Banners { [weak self] signal in
            guard let self else {return}
            switch signal {
            case .desktop: self.classifyBanner(hintPhone: false)
            case .phone: self.classifyBanner(hintPhone: true)
            case .needsAccess: self.observer=nil;self.access(true)
            default: break
            }
          }
          self.observer=monitor
          monitor.start()
        }
      }
    }
  }
}
