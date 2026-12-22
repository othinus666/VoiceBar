import Foundation
import Security

// The only values crossing the private app-service connection are settings flags
// and these fixed event codes. Never send strings, paths or arbitrary payloads.
@objc protocol LocalObserverControl {
  func checkForwarding(_ reply: @escaping (Int) -> Void)
  func start(_ banners: Bool, tasks: Bool, prompt: Bool, reply: @escaping (Int) -> Void)
}
@objc protocol LocalObserverSink {
  func received(_ value: Int)
}
enum Signal: Int { case desktop = 1, phone, task, needsAccess }
enum Bridge {
  #if INTEGRATION
  static let app = "local.voicebar.VoiceBar.Integration"
  #else
  static let app = "local.voicebar.VoiceBar"
  #endif
  static let service = app + ".Observer"
  static func requirement(for bundle: URL, identifier: String) -> String? {
    var code: SecStaticCode?
    var info: CFDictionary?
    guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == 0, let code,
      SecStaticCodeCheckValidity(code,[],nil) == 0,
      SecCodeCopySigningInformation(code,SecCSFlags(rawValue:kSecCSSigningInformation),&info) == 0,
      let data = info as? [String:Any], data[kSecCodeInfoIdentifier as String] as? String == identifier,
      let hash = data[kSecCodeInfoUnique as String] as? Data, hash.count == 20 else {return nil}
    return "cdhash H\"" + hash.map { String(format:"%02x",$0) }.joined() + "\""
  }
}

struct LockState {
  var last: Bool?
  mutating func transition(_ current: Bool?) -> Bool? {
    guard let current else { return nil }
    defer {last = current}
    guard let last, last != current else { return nil }
    return current
  }
}

enum BannerKind {
  static let sourcePattern = #"^\[[a-zA-Z0-9._-]+:[0-9A-Fa-f]{8}:[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}\]\[record: .*"#
  static let bannerPredicate = #"processImagePath == "/System/Library/CoreServices/NotificationCenter.app/Contents/MacOS/NotificationCenter" AND subsystem == "com.apple.unc" AND category == "banner" AND eventMessage CONTAINS "] displaying as banner, body:""#
  static let predicate = bannerPredicate + #" AND eventMessage MATCHES ""# + sourcePattern.replacingOccurrences(of:"\\",with:"\\\\") + "\""

  static func classify(_ status: Int, hintPhone: Bool) -> Signal? {
    switch status {
    case 2: .phone
    case 1: hintPhone ? .phone : .desktop
    default: nil
    }
  }

  static func fromPhone(_ value:String, marker:String = "From iPhone") -> Bool {
    let compact = value.lowercased().filter { !$0.isWhitespace && !$0.isNewline }
    return [marker,"来自iPhone","來自iPhone","from iPhone","iPhoneから"].contains {
      let label = $0.lowercased().filter { !$0.isWhitespace }
      return !label.isEmpty && (compact == label || compact.hasSuffix("，"+label) ||
        compact.hasSuffix(","+label) || compact.hasSuffix("、"+label))
    }
  }
}
