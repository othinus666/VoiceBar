import AppKit

final class Endpoint: NSObject, LocalObserverControl, @unchecked Sendable {
  private weak var connection: NSXPCConnection?
  @MainActor private var tasks: TaskSource?
  init(_ connection: NSXPCConnection) { self.connection = connection }
  @MainActor private var authorized = false
  @MainActor private var checking = false
  func checkForwarding(_ reply:@escaping (Int)->Void) {
    let respond = Reply(reply)
    Task { @MainActor [weak self] in
      guard let self,authorized,!checking,connection != nil else {respond.call(0);return}
      checking=true
      let status = await Task.detached(priority:.utility) {Forwarding.matches()}.value
      checking=false
      respond.call(status)
    }
  }
  func send(_ code: Signal) {
    (connection?.remoteObjectProxy as? LocalObserverSink)?.received(code.rawValue)
  }
  func start(_ observe: Bool, tasks: Bool, prompt: Bool, reply: @escaping (Int) -> Void) {
    let respond = Reply(reply)
    Task { @MainActor [weak self] in
      guard let self, let connection else {return}
      var state = 0
      authorized = observe
      if tasks && self.tasks == nil {
        let source = TaskSource(session:UInt32(bitPattern:connection.auditSessionIdentifier)) { [weak self] in self?.send(.task) }
        if source.start() { self.tasks = source } else { state |= 2 }
      }
      respond.call(state)
    }
  }
  @MainActor func stop() {
    authorized=false
    tasks?.stop()
    tasks = nil
  }
}
private struct Reply: @unchecked Sendable {
  let call: (Int)->Void
  init(_ call:@escaping(Int)->Void) {self.call = call}
}

@main
final class Service: NSObject, NSXPCListenerDelegate {
  func listener(_ listener:NSXPCListener,shouldAcceptNewConnection connection:NSXPCConnection) -> Bool {
    let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    #if !INTEGRATION
    guard app.resolvingSymlinksInPath().path == "/Applications/VoiceBar.app" else {return false}
    #endif
    guard connection.effectiveUserIdentifier == getuid(),
          let requirement = Bridge.requirement(for:app,identifier:Bridge.app) else {return false}
    connection.setCodeSigningRequirement(requirement)
    let endpoint = Endpoint(connection)
    connection.exportedInterface = NSXPCInterface(with:LocalObserverControl.self)
    connection.remoteObjectInterface = NSXPCInterface(with:LocalObserverSink.self)
    connection.exportedObject = endpoint
    connection.invalidationHandler = { Task { @MainActor in endpoint.stop() } }
    connection.resume()
    return true
  }
  static func main() {
    let delegate = Service()
    let listener = NSXPCListener.service()
    listener.delegate = delegate
    withExtendedLifetime(delegate) {
      listener.resume()
      RunLoop.main.run()
    }
  }
}
