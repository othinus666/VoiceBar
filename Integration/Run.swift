import ServiceManagement
import SwiftUI

// Separate test executable and container. Nothing in Integration is linked into VoiceBar.
@main @MainActor
final class Integration: NSObject, NSApplicationDelegate {
  static func main() {
    let app = NSApplication.shared
    let delegate = Integration()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
  let controller = Controller()
  func record(_ text: String) {
    FileHandle.standardOutput.write(Data((text + "\n").utf8))
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    Task { [self] in
      do {
        if CommandLine.arguments.contains("--sources") {
          let client = Subscriptions()
          var policy = Policy()
          policy.enabled = [.lock,.unlock,.notice,.phone,.taskFailure]
          client.send = { [weak self] event,_ in self?.record("EVENT " + event.id) }
          client.problem = { [weak self] error in self?.record("PROBLEM " + error) }
          client.access = { [weak self] pending in self?.record("BRIDGE READY needsApproval=\(pending)") }
          record("SESSION known=\(Subscriptions.locked() != nil)")
          client.start(policy)
          try await Task.sleep(for:.seconds(CommandLine.arguments.contains("--long") ? 22:6))
          client.stop()
        } else if CommandLine.arguments.contains("--layout") {
          try await layout()
        } else {
          try await runTest()
        }
      } catch { record("ERROR " + error.localizedDescription) }
      controller.stop()
      NSApp.terminate(nil)
    }
  }
  private func layout() async throws {
    let c = controller
    guard c.packs.isEmpty else { throw Failure("需要空白测试容器") }
    let host = NSHostingController(rootView: Panel(c: c))
    host.sizingOptions = [.preferredContentSize]
    let anchor = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 24, height: 24),
      styleMask: .borderless, backing: .buffered, defer: false)
    let screen = NSScreen.main!.visibleFrame
    anchor.setFrameTopLeftPoint(NSPoint(x: screen.maxX - 200, y: screen.maxY))
    anchor.orderFront(nil)
    let pop = NSPopover()
    pop.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    pop.contentViewController = host
    pop.contentSize = host.view.fittingSize
    pop.show(relativeTo: anchor.contentView!.bounds, of: anchor.contentView!, preferredEdge: .minY)
    defer {
      pop.close()
      anchor.orderOut(nil)
    }
    try await Task.sleep(for: .milliseconds(450))
    var matches = true
    func size(_ label: String) -> CGFloat {
      let value = host.view.fittingSize
      record("SIZE \(label) target=\(value) actual=\(host.view.frame.size)")
      if abs(value.height - host.view.frame.height) > 1 { matches = false }
      return value.height
    }
    let home = size("home")
    guard Bundle.main.bundleIdentifier == "local.voicebar.VoiceBar.Integration",
      !FileManager.default.fileExists(atPath: c.library.settings.path),
      let url = Bundle.main.url(forResource: "A", withExtension: nil)
    else { throw Failure("测试环境不匹配") }
    defer {
      c.stop()
      try? c.library.clear()
    }
    c.startCreation()
    c.proposedName = "  测试角色  "
    try await Task.sleep(for: .milliseconds(450))
    _ = size("creation")
    for accept in [false, true] {
      c.draft = try Importer(c.library, name: "A").run([url], characterName: c.characterName)
      try await Task.sleep(for: .milliseconds(450))
      _ = size("preview")
      c.commit(accept)
      try await Task.sleep(for: .milliseconds(450))
      if !accept {
        guard c.creating, c.characterName == "测试角色", c.packs.isEmpty else {
          throw Failure("重新选择失败")
        }
      }
    }
    guard c.pack?.displayName == "测试角色", c.pack?.paths(.launch).count == 1,
      !c.creating, c.policy.enabled.isEmpty, c.blocked
    else { throw Failure("创建未通过") }
    _ = size("created")
    record("CREATE OK")
    c.showHeadphones()
    try await Task.sleep(for: .milliseconds(700))
    _ = size("headphones")
    record("OUTPUTS \(c.choices.count) eligible=\(c.choices.filter(\.headphones).count)")
    if let selected = c.choices.first(where: { $0.device == c.defaultDevice && $0.headphones }) {
      c.policy.volume = 0
      c.approve(selected, allowed: true)
      let saved = try JSONDecoder().decode(Policy.self, from: Data(contentsOf: c.library.settings))
      guard !c.blocked, saved.headphones.contains(selected.uid),
        let path = c.pack?.paths(.launch).first
      else { throw Failure("未保存或被阻止 " + c.message) }
      c.play(Request(event: .launch, entity: "", preview: path))
      let playing =
        c.speaker.player?.isPlaying == true && c.speaker.player?.currentDevice == selected.uid
      record("HEADPHONES saved=true bound=\(playing) \(c.message)")
      c.approve(selected, allowed: false)
      guard c.blocked, c.speaker.player == nil, c.policy.headphones.isEmpty else {
        throw Failure("取消后未静音")
      }
      record("REVOKE OK")
    }
    for page in [0, 1, 2, 3, 4, -1] {
      c.page = page
      try await Task.sleep(for: .milliseconds(600))
      _ = size("page-\(page)")
      if (0...2).contains(page) {
        let battery = Watch.snapshot() != nil
        c.setGroup(page, hasBattery: battery, enabled: true)
        let saved = try JSONDecoder().decode(
          Policy.self, from: Data(contentsOf: c.library.settings))
        guard saved.enabled == Event.selectable(in: page, hasBattery: battery), saved.strict,
          saved.enabled.allSatisfy({ $0.supported })
        else { throw Failure("批量开启异常") }
        c.setGroup(page, hasBattery: battery, enabled: false)
        guard c.policy.enabled.isEmpty else { throw Failure("批量关闭异常") }
        record("GROUP \(page) enabled=\(saved.enabled.count) cleared=true")
      }
    }
    host.rootView = Panel(c: c, availableHeight: 500)
    c.page = 2
    try await Task.sleep(for: .milliseconds(600))
    let compact = size("small")
    guard matches, home < 350, home > 240, compact <= 400, compact > 300 else {
      throw Failure("窗口尺寸异常")
    }
    record("LAYOUT OK")
  }
  func runTest() async throws {
    let c = controller
    guard Bundle.main.bundleIdentifier == "local.voicebar.VoiceBar.Integration",
      c.packs.isEmpty, !FileManager.default.fileExists(atPath: c.library.settings.path)
    else { throw Failure("测试环境非空") }
    defer {
      c.stop()
      try? c.library.clear()
    }
    for name in ["A", "B"] {
      guard let url = Bundle.main.url(forResource: name, withExtension: nil) else {
        throw Failure("音频缺失")
      }
      c.draft = try Importer(c.library, name: name).run([url])
      c.commit(true)
    }
    let fixture = Bundle.main.bundleURL.appending(path: "Contents/Helpers/Fixture.app")
    let app = try Identity.read(fixture)
    c.policy.apps = [app]
    c.policy.volume = 0.16
    c.policy.enabled = [.launch, .quit]
    c.policy.cooldown = 0
    guard c.packs.count == 2, c.blocked else { throw Failure("默认保护异常") }
    record("BASE default audio blocked, roles=2, login=\(c.login.rawValue)")
    c.policy.strict = false
    for i in 0..<100 {
      c.select(c.packs[i % 2].id)
      c.policy.paused = true
      c.configure()
      c.policy.paused = false
    }
    record("SWITCH 100 complete")
    c.policy.paused = true
    c.configure()
    for index in 0..<100 {
      autoreleasepool {
        c.page = (index % 6) - 1
        let host = NSHostingController(rootView: Panel(c: c))
        let size = host.view.fittingSize
        if index < 6 { record("LAYOUT \(c.page) \(size)") }
      }
      if index % 10 == 0 { await Task.yield() }
    }
    record("LAYOUT 100 complete")
    c.policy.paused = false
    let original = c.watch.protect
    c.watch.protect = { [weak self, weak c] active in
      original(active)
      if active, let c { self?.record("MEETING stopped=\(c.speaker.player == nil && c.blocked)") }
    }
    for (index, scenario) in ["A", "B", "off", "meeting", "presentation"].enumerated() {
      c.policy.enabled = scenario == "off" ? [] : [.launch, .quit]
      c.policy.meetings = scenario == "meeting" ? [app] : []
      c.policy.presenting = scenario == "presentation"
      c.select(c.packs[index % 2].id)
      var launches = 0
      var quits = 0
      c.watch.send = { [weak self] e, id in
        if e == .launch { launches += 1 }
        if e == .quit { quits += 1 }
        self?.controller.play(Request(event: e, entity: id))
        self?.record(
          "EVENT \(scenario) \(e.rawValue) \(id) playing=\(self?.controller.speaker.player?.isPlaying == true) recent=\(self?.controller.recent ?? "")"
        )
      }
      record("READY \(scenario) blocked=\(c.blocked) problem=\(c.message)")
      if scenario == "presentation", let path = c.pack?.paths(.launch).first {
        c.play(Request(event: .launch, entity: "", preview: path))
        record("PREVIEW blocked=\(c.speaker.player == nil)")
      }
      try await Task.sleep(for: .seconds(4))
      record(
        "RESULT \(scenario) launches=\(launches) quits=\(quits) message=\(c.message) meeting=\(c.meeting)"
      )
    }
    c.clear()
    try await Task.sleep(for: .milliseconds(500))
    let remaining = try c.library.read()
    record(
      "CLEAR roles=\(remaining.count) policy=\(FileManager.default.fileExists(atPath:c.library.settings.path)) login=\(c.login.rawValue) \(c.message)"
    )
  }
}
