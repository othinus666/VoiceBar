import Foundation

enum Event: String, CaseIterable, Codable, Identifiable {
  case welcome = "app.welcome"
  case sleep = "system.sleep"
  case dark = "screen.sleep"
  case light = "screen.wake"
  case lock = "system.lock"
  case unlock = "system.unlock"
  case low = "power.low"
  case critical = "power.critical"
  case ac = "power.connected"
  case battery = "power.disconnected"
  case mount = "device.connected"
  case remove = "device.disconnected"
  case usb = "device.usb"
  case launch = "app.launch"
  case quit = "app.quit"
  case agentSuccess = "agent.success"
  case systemWarning = "warning.system"
  case taskFailure = "task.failure"
  case end = "agent.turnEnded"
  case approval = "approval.request"
  case notice = "notification.desktop"
  case phone = "notification.phone"
  case mail = "mail.new"
  case trash = "trash.empty"
  case warning = "warning.general"
  case error = "error.general"
  var id: String { rawValue }
  var group: Int {
    switch self {
    case .welcome, .sleep, .dark, .light, .lock, .unlock: 0
    case .low, .critical, .ac, .battery, .mount, .remove, .usb: 1
    default: 2
    }
  }
  static func visible(in group: Int, hasBattery: Bool) -> [Event] {
    allCases.filter {
      $0.supported && $0.group == group && (hasBattery || ![.low, .critical, .ac, .battery].contains($0))
    }
  }
  static func selectable(in group: Int, hasBattery: Bool) -> Set<Event> {
    Set(visible(in: group, hasBattery: hasBattery))
  }
  var supported: Bool {
    switch self {
    case .usb, .agentSuccess, .systemWarning, .end, .approval, .mail, .trash: false
    default: true
    }
  }
  var title: String {
    switch self {
    case .welcome: "应用启动欢迎"
    case .sleep: "睡眠前"
    case .dark: "屏幕熄灭"
    case .light: "屏幕点亮"
    case .lock: "锁屏"
    case .unlock: "解锁"
    case .low: "电量低至 20%"
    case .critical: "电量低至 10%"
    case .ac: "接入电源"
    case .battery: "拔出电源"
    case .mount: "外置盘连接"
    case .remove: "外置盘移除"
    case .usb: "其他 USB 设备"
    case .launch: "指定应用启动"
    case .quit: "指定应用退出"
    case .agentSuccess: "AI 任务完成"
    case .systemWarning: "系统警告"
    case .taskFailure: "VS Code 任务失败"
    case .end: "AI 回合结束"
    case .approval: "请求操作"
    case .notice: "桌面通知"
    case .phone: "iPhone 通知"
    case .mail: "新邮件"
    case .trash: "清空废纸篓"
    case .warning: "导入警告"
    case .error: "本应用操作失败"
    }
  }
  static func match(_ name: String) -> [Event] {
    let key = name.precomposedStringWithCanonicalMapping
      .replacingOccurrences(of: #"[_ -]*[0-9]+$"#, with: "", options: .regularExpression)
    let table: [String: [Event]] = [
      "Windowsログオン": [.welcome, .unlock], "Windowsログオフ": [.lock], "Windowsの終了": [.sleep],
      "バッテリー低下": [.low], "バッテリー切れ": [.critical], "デバイスの接続": [.mount],
      "デバイスの切断": [.remove], "プログラムの起動": [.launch], "プログラムの終了": [.quit],
      "印刷完了": [.end], "システム通知": [.notice], "メッセージ（情報）": [.phone],
      "新着メールの通知": [.mail], "ゴミ箱を空にする": [.trash], "メッセージ（警告）": [.warning],
      "一般の警告音": [.warning], "システムエラー": [.error], "プログラムエラー": [.error, .taskFailure],
      "メッセージ（問い合わせ）": [.approval],
    ]
    return table.first { key.hasSuffix($0.key) }?.value ?? []
  }
}

struct Identity: Codable, Equatable, Identifiable {
  let id: String
  let requirement: Data
}
struct Policy: Codable {
  var selected: UUID?
  var volume = 0.65, cooldown = 5.0
  var paused = false, presenting = false, strict = true, avoid = true, foreground = false
  var headphones: Set<String> = []
  var apps: [Identity] = [], meetings: [Identity] = []
  var enabled: Set<Event> = []
  mutating func setGroup(_ group: Int, hasBattery: Bool, enabled on: Bool) {
    let targets = Event.selectable(in: group, hasBattery: hasBattery)
    if on { enabled.formUnion(targets) } else { enabled.subtract(targets) }
  }
}
struct Pack: Codable, Identifiable {
  static func cleanName(_ name: String) -> String {
    String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
  }
  var schemaVersion = 1
  let id: UUID
  var displayName: String
  var events: [String: [String]] = [:]
  var labels: [String: String] = [:]
  var fallback: Set<Event> = []
  var firstOnly: Set<Event> = []
  var unassigned: [String] {
    let used = Set(events.values.joined())
    return labels.keys.filter { !used.contains($0) }
  }
  func paths(_ event: Event) -> [String] {
    let all = events[event.id] ?? []
    let direct = firstOnly.contains(event) ? Array(all.prefix(1)) : all
    guard direct.isEmpty, fallback.contains(event), event == .ac || event == .battery else {
      return direct
    }
    return paths(event == .ac ? .mount : .remove)
  }
}

struct Power {
  var last: (ac: Bool, level: Int)?
  var low = true, critical = true
  mutating func update(ac: Bool, level: Int) -> [Event] {
    defer { last = (ac, level) }
    guard let last else {
      low = level > 20
      critical = level > 10
      return []
    }
    if level >= 23 { low = true }
    if level >= 13 { critical = true }
    var result: [Event] = ac == last.ac ? [] : [ac ? .ac : .battery]
    if !ac {
      if critical && last.level > 10 && level <= 10 {
        result.append(.critical)
      } else if low && last.level > 20 && level <= 20 {
        result.append(.low)
      }
    }
    if level <= 20 { low = false }
    if level <= 10 { critical = false }
    return result
  }
}

// Owned by the main actor. Cooldowns start only when AVAudioPlayer accepts playback.
struct Router {
  var bags: [Event: [String]] = [:], last: [Event: String] = [:]
  var times: [String: ContinuousClock.Instant] = [:]
  func allowed(
    _ event: Event, _ entity: String, _ policy: Policy, now: ContinuousClock.Instant = .now
  ) -> Bool {
    guard event.supported, policy.enabled.contains(event), !policy.paused, !policy.presenting
    else { return false }
    return times[event.id + ":" + entity].map { $0.duration(to: now) >= .seconds(policy.cooldown) }
      ?? true
  }
  mutating func pick(_ event: Event, _ paths: [String]) -> String? {
    if bags[event]?.isEmpty != false {
      var next = paths.shuffled()
      if next.count > 1 && next.last == last[event] { next.swapAt(0, next.count - 1) }
      bags[event] = next
    }
    return bags[event]?.popLast()
  }
  mutating func played(
    _ event: Event, _ entity: String, _ path: String, now: ContinuousClock.Instant = .now
  ) {
    last[event] = path
    times = times.filter { $0.value.duration(to: now) < .seconds(60) }
    times[event.id + ":" + entity] = now
    times[path] = now
  }
}
