import Foundation

enum Forwarding {
  // No shell, caller-supplied filters, paths or time ranges. The system applies
  // the predicate before producing output. Never decode a log message.
  // Returns: 0 = no recent banner (e.g. Notification Center sidebar opened),
  //          1 = local desktop banner, 2 = iPhone forwarded banner.
  static func matches() -> Int {
    guard query(BannerKind.bannerPredicate) == true else { return 0 }
    return query(BannerKind.predicate) == true ? 2 : 1
  }

  private static func query(_ predicate: String) -> Bool? {
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/bin/log")
    tool.arguments = ["show", "--last", "3s", "--style", "ndjson", "--predicate", predicate]
    tool.environment = ["LC_ALL": "C"]
    let pipe = Pipe()
    tool.standardOutput = pipe
    tool.standardError = FileHandle.nullDevice
    tool.standardInput = FileHandle.nullDevice
    do { try tool.run() } catch { return nil }
    let timeout = DispatchWorkItem { if tool.isRunning { tool.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + 1.7, execute: timeout)
    defer { timeout.cancel() }
    var found = false
    // Each event contains machTimestamp. The end-of-query stats record does not.
    let marker = Data("\"machTimestamp\"".utf8)
    var tail = Data()
    while let chunk = try? pipe.fileHandleForReading.read(upToCount: 4096), !chunk.isEmpty {
      if !found {
        tail.append(chunk)
        found = tail.range(of: marker) != nil
        tail = tail.suffix(marker.count)
      }
    }
    tool.waitUntilExit()
    guard tool.terminationStatus == 0 else { return nil }
    return found
  }
}
