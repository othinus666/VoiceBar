import AVFoundation
import CoreAudio
import Foundation
import Testing

@testable import VoiceBar

@Test func onlyIdleBluetoothNeedsWarmup() {
  for transport in [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE] {
    #expect(Output.startupDelay(transport: transport, running: false) == 0.15)
    #expect(Output.startupDelay(transport: transport, running: true) == 0)
  }
  for transport in [kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeUSB, UInt32(0)] {
    #expect(Output.startupDelay(transport: transport, running: false) == 0)
  }
}

@Test func powerEdges() {
  var p = Power()
  #expect(p.update(ac: false, level: 21).isEmpty)
  #expect(p.update(ac: false, level: 9) == [.critical])
  #expect(p.update(ac: true, level: 12) == [.ac])
  #expect(p.update(ac: false, level: 10) == [.battery])
  #expect(p.update(ac: false, level: 23).isEmpty)
  #expect(p.update(ac: false, level: 19) == [.low])
  #expect(p.update(ac: false, level: 10) == [.critical])
}
@Test func privacy() {
  var p = Policy()
  #expect(p.enabled.isEmpty && p.strict && p.avoid && p.headphones.isEmpty)
  p.enabled = Set(Event.allCases)
  for e in Event.allCases where !e.supported { #expect(!Router().allowed(e, "", p)) }
  p.presenting = true
  #expect(!Router().allowed(.launch, "", p))
}
@Test func pools() {
  var r = Router()
  var p = Policy()
  p.enabled = [.launch]
  let now = ContinuousClock.now
  var last = ""
  for _ in 0..<100 {
    let value = r.pick(.launch, ["a", "b"])!
    #expect(last != value)
    r.played(.launch, "x", value, now: now)
    last = value
  }
  #expect(!r.allowed(.launch, "x", p, now: now.advanced(by: .seconds(4))))
  #expect(r.allowed(.launch, "x", p, now: now.advanced(by: .seconds(5))))
  #expect(r.allowed(.launch, "y", p, now: now))
  #expect(r.pick(.quit, []) == nil)
}
@Test func files() throws {
  let fm = FileManager.default
  let temp = URL(filePath: "/private/tmp").appending(path: UUID().uuidString)
  let library = Library(root: temp.appending(path: "library"))
  try library.prepare()
  defer { try? fm.removeItem(at: temp) }
  let src = temp.appending(path: "source")
  try fm.createDirectory(at: src, withIntermediateDirectories: true)
  let url = src.appending(path: "小音_システムエラー_02.wav")
  let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
  let buffer = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4800)!
  buffer.frameLength = 4800
  try AVAudioFile(forWriting: url, settings: fmt.settings).write(from: buffer)
  try fm.copyItem(at: url, to: src.appending(path: "other.wav"))
  let draft = try Importer(library, name: "A").run([src])
  #expect(draft.pack.labels.count == 1 && draft.pack.paths(.error).count == 1)
  try library.save(draft.pack, stage: draft.stage)
  #expect(try library.read().first?.id == draft.pack.id)
  try fm.createSymbolicLink(at: src.appending(path: "link.wav"), withDestinationURL: url)
  #expect(throws: Failure.self) { try Importer(library, name: "B").run([src]) }
  try library.clear()
  #expect(try library.read().isEmpty)
  #expect(fm.fileExists(atPath: url.path))
}

private func withSource(_ perform: (Library, URL) throws -> Void) throws {
  let base = URL(filePath: "/private/tmp").appending(path: UUID().uuidString)
  let lib = Library(root: base.appending(path: "library"))
  let src = base.appending(path: "src")
  try lib.prepare()
  defer { try? FileManager.default.removeItem(at: base) }
  try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
  try perform(lib, src)
}
private func tone(_ url: URL, _ frames: UInt32 = 4800) throws {
  let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
  let buffer = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames)!
  buffer.frameLength = frames
  try AVAudioFile(forWriting: url, settings: fmt.settings).write(from: buffer)
}
@Test func compatibility() throws {
  try withSource { lib, src in
    try tone(src.appending(path: "a.wav"))
    try tone(src.appending(path: "b.wav"), 6400)
    try tone(src.appending(path: "c.wav"), 8000)
    let scheme =
      #"{"format":1,"name":"Set","events":{"app_open":["missing.wav","b.wav","a.wav"],"other":["c.wav"]},"import_root":"/tmp","enabled":true}"#
    try Data(scheme.utf8).write(to: src.appending(path: "scheme.json"))
    var p = try Importer(lib, name: "other").run([src]).pack
    #expect(p.displayName == "Set")
    #expect(p.paths(.launch).count == 1)
    #expect(p.labels[p.paths(.launch)[0]] == "b.wav")
    p.firstOnly.remove(.launch)
    #expect(p.paths(.launch).count == 2)
    #expect(p.unassigned.count == 1)
  }
}
@Test func rejectAndRollback() throws {
  try withSource { lib, src in
    let fm = FileManager.default
    let sound = src.appending(path: "ok.wav")
    try tone(sound)
    let json = src.appending(path: "manifest.json")
    for path in [
      "/private/tmp/file.wav", "../ok.wav", "a/../../ok.wav", "./ok.wav", "not-found.wav",
      "Audio//ok.wav", "file:ok.wav",
    ] {
      let data = #"{"schemaVersion":1,"displayName":"X","events":{"app.launch":["\#(path)"]}}"#
      try Data(data.utf8).write(to: json)
      #expect(throws: Failure.self) { try Importer(lib, name: "bad").run([src]) }
    }
    try Data(#"{"schemaVersion":99,"displayName":"X","events":{}}"#.utf8).write(to: json)
    #expect(throws: Failure.self) { try Importer(lib, name: "bad").run([src]) }
    try fm.removeItem(at: json)
    let script = src.appending(path: "run.sh")
    try Data("test".utf8).write(to: script)
    #expect(throws: Failure.self) { try Importer(lib, name: "bad").run([src]) }
    try fm.removeItem(at: script)
    try tone(src.appending(path: "long.wav"), 720001)
    #expect(throws: Failure.self) { try Importer(lib, name: "bad").run([src]) }
    #expect(try fm.contentsOfDirectory(atPath: lib.root.path) == ["Characters"])
  }
}
@Test func isolation() throws {
  try withSource { lib, src in
    try tone(src.appending(path: "a.wav"))
    let data =
      #"{"schemaVersion":1,"id":"external","displayName":"X","events":{"device.connected":["a.wav"]},"enabled":["app.launch"]}"#
    try Data(data.utf8).write(to: src.appending(path: "manifest.json"))
    let first = try Importer(lib, name: "X").run([src])
    let second = try Importer(lib, name: "X").run([src])
    #expect(first.pack.id != second.pack.id)
    var p = first.pack
    #expect(p.paths(.ac).isEmpty)
    p.fallback.insert(.ac)
    #expect(p.paths(.ac) == p.paths(.mount))
    try lib.save(p, stage: first.stage)
    try FileManager.default.removeItem(at: src)
    #expect(
      FileManager.default.fileExists(atPath: lib.folder(p.id).appending(path: p.paths(.ac)[0]).path)
    )
    #expect(!FileManager.default.fileExists(atPath: lib.settings.path))
  }
}

@Test func incompatibleRequirement() throws {
  let identity = try Identity.read(URL(filePath: "/System/Applications/Calculator.app"))
  #expect(!identity.matches(ProcessInfo.processInfo.processIdentifier))
  let invalid = Identity(id: identity.id, requirement: Data([0, 1, 2, 3]))
  #expect(!invalid.matches(ProcessInfo.processInfo.processIdentifier))
}

@Test func pressureLimits() throws {
  try withSource { lib, src in
    let fm = FileManager.default
    let oversized = src.appending(path: "large.wav")
    try Data("RIFF".utf8).write(to: oversized)
    let handle = try FileHandle(forWritingTo: oversized)
    try handle.truncate(atOffset: 256 * 1024 * 1024 + 1)
    try handle.close()
    #expect(throws: Failure.self) { try Importer(lib, name: "limit").run([src]) }
    try fm.removeItem(at: oversized)
    let sample = src.appending(path: "0.wav")
    try tone(sample, 480)
    for i in 1...500 {
      try fm.copyItem(at: sample, to: src.appending(path: "\(i).wav"))
    }
    #expect(throws: Failure.self) { try Importer(lib, name: "limit").run([src]) }
    #expect(try fm.contentsOfDirectory(atPath: lib.root.path) == ["Characters"])
  }
}

@Test func boundaryAndReset() {
  var p = Power()
  #expect(p.update(ac: true, level: 100).isEmpty)
  #expect(p.update(ac: true, level: 80).isEmpty)
  #expect(p.update(ac: false, level: 79) == [.battery])
  #expect(p.update(ac: false, level: 20) == [.low])
  #expect(p.update(ac: false, level: 22).isEmpty)
  #expect(p.update(ac: false, level: 20).isEmpty)
  #expect(p.update(ac: false, level: 23).isEmpty)
  #expect(p.update(ac: false, level: 20) == [.low])
  p = Power()
  #expect(p.update(ac: false, level: 5).isEmpty)
}

@Test func creationUsesChosenName() throws {
  try withSource { lib, src in
    try tone(src.appending(path: "voice.wav"))
    let contents = #"{"schemaVersion":1,"displayName":"旧名称","events":{"app.launch":["voice.wav"]}}"#
    try Data(contents.utf8).write(to: src.appending(path: "manifest.json"))
    #expect(throws: Failure.self) {
      try Importer(lib, name: "A").run([src], characterName: "  \n ")
    }
    let create = try Importer(lib, name: "A").run([src], characterName: "  小音  ")
    #expect(create.pack.displayName == "小音")
    #expect(create.pack.paths(.launch).count == 1)
    let existing = try Importer(lib, name: "A").run([src])
    #expect(existing.pack.displayName == "旧名称")
    #expect(create.pack.id != existing.pack.id)
    #expect(try lib.read().isEmpty)
    try lib.save(create.pack, stage: create.stage)
    #expect(try lib.read().first?.displayName == "小音")
    #expect(!FileManager.default.fileExists(atPath: lib.settings.path))
  }
}

@Test func routeEligibility() {
  let bt = kAudioDeviceTransportTypeBluetooth
  let hp = kAudioStreamTerminalTypeHeadphones
  #expect(Output.rejection(transport: bt, terminals: [hp]) == nil)
  #expect(Output.rejection(transport: bt, terminals: [hp, hp]) == nil)
  #expect(Output.rejection(transport: kAudioDeviceTransportTypeUSB, terminals: [0x0302]) == nil)
  #expect(Output.rejection(transport: kAudioDeviceTransportTypeBuiltIn, terminals: [0x0301]) != nil)
  #expect(Output.rejection(transport: bt, terminals: [hp, 0]) != nil)
  #expect(Output.rejection(transport: bt, terminals: []) != nil)
  #expect(Output.rejection(transport: bt, terminals: [kAudioStreamTerminalTypeSpeaker]) != nil)
  for transport in [
    kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate,
    kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeHDMI,
  ] {
    #expect(Output.rejection(transport: transport, terminals: [hp]) != nil)
  }
}

@Test func groupChangesOnlyAvailableRules() {
  let targets: [Set<Event>] = [
    [.welcome, .sleep, .dark, .light, .lock, .unlock],
    [.low, .critical, .ac, .battery, .mount, .remove],
    [.launch, .quit, .warning, .error, .taskFailure, .notice, .phone],
  ]
  for (index, group) in targets.enumerated() {
    var p = Policy()
    let other: Event = index == 0 ? .launch : .sleep
    p.enabled = [other, group.first!]
    p.paused = true
    p.headphones = ["test"]
    for _ in 0..<2 { p.setGroup(index, hasBattery: true, enabled: true) }
    #expect(p.enabled == group.union([other]))
    #expect(p.enabled.allSatisfy { $0.supported })
    p.setGroup(index, hasBattery: true, enabled: false)
    #expect(p.enabled == [other])
    #expect(p.paused && p.strict && p.avoid && p.headphones == ["test"])
  }
  var desktop = Policy()
  desktop.setGroup(1, hasBattery: false, enabled: true)
  #expect(desktop.enabled == [.mount, .remove])
  desktop.setGroup(3, hasBattery: true, enabled: true)
  #expect(desktop.enabled == [.mount, .remove])
}

@Test func onlySupportedRulesAreShown() {
  let all = (0...2).flatMap { Event.visible(in:$0,hasBattery:true) }
  #expect(all.allSatisfy { $0.supported })
  #expect(!all.contains(.agentSuccess))
  #expect(all.contains(.phone) && all.contains(.lock) && all.contains(.taskFailure))
}

@Test func sessionTransitions() {
  var state = LockState()
  #expect(state.transition(false) == nil)
  #expect(state.transition(false) == nil)
  #expect(state.transition(true) == true)
  #expect(state.transition(nil) == nil)
  #expect(state.transition(true) == nil)
  #expect(state.transition(false) == false)
}
@Test func forwardedMarkers() {
  for label in ["来自 iPhone","提示，来自iPhone","App, stacked, from iPhone","通知、來自iPhone"] {
    #expect(BannerKind.fromPhone(label))
  }
  #expect(!BannerKind.fromPhone("iPhone"))
  #expect(!BannerKind.fromPhone("在 iPhone 上打开"))
  #expect(!BannerKind.fromPhone("普通通知"))
}

@Test func forwardingSignature() {
  let regex = NSPredicate(format:"SELF MATCHES %@", BannerKind.sourcePattern)
  #expect(regex.evaluate(with:"[com.example.app:0123ABCD:abcd-09ef][record: x] displaying as banner, body:"))
  for text in ["[com.example.app:0123ABCD][record: x]", "[com.example.app:0123ABCD:abcd-09ef][other]", "[com.example.app:0123ABCD:abcd-09eg][record: x]", "[com.example.app:0123ABCD][record: abcd-09ef]"] {
    #expect(!regex.evaluate(with:text))
  }
  #expect(BannerKind.predicate.hasPrefix(BannerKind.bannerPredicate))
  #expect(BannerKind.classify(0, hintPhone: false) == nil)
  #expect(BannerKind.classify(0, hintPhone: true) == nil)
  #expect(BannerKind.classify(1, hintPhone: false) == .desktop)
  #expect(BannerKind.classify(1, hintPhone: true) == .phone)
  #expect(BannerKind.classify(2, hintPhone: false) == .phone)
  #expect(BannerKind.classify(2, hintPhone: true) == .phone)
}

@Test func zipExportAndImportRoundTrip() throws {
  try withSource { lib, src in
    try tone(src.appending(path: "小音_プログラムの起動.wav"), 4800)
    try tone(src.appending(path: "extra.wav"), 6400)
    let initial = try Importer(lib, name: "小音").run([src], characterName: "小音")
    var saved = initial.pack
    saved.fallback = [.ac]
    saved.firstOnly = [.launch]
    try lib.save(saved, stage: initial.stage)

    let zipURL = src.deletingLastPathComponent().appending(path: "小音.zip")
    try PackArchive.export(saved, from: lib, to: zipURL)
    #expect(FileManager.default.fileExists(atPath: zipURL.path))

    let reimported = try Importer(lib, name: "ignored").run([zipURL])
    defer { try? FileManager.default.removeItem(at: reimported.stage) }
    #expect(reimported.pack.displayName == "小音")
    #expect(reimported.pack.labels.count == 2)
    #expect(reimported.pack.paths(.launch).count == 1)
    #expect(reimported.pack.unassigned.count == 1)
    #expect(reimported.pack.fallback == [.ac])
    #expect(reimported.pack.firstOnly == [.launch])
    #expect(Set(reimported.pack.labels.values) == Set(saved.labels.values))

    // Reject path traversal inside a crafted ZIP.
    let badZip = src.deletingLastPathComponent().appending(path: "bad.zip")
    try PackArchive.writeZip([("../evil.wav", Data("RIFF0000WAVE".utf8))]).write(to: badZip)
    #expect(throws: Error.self) { _ = try Importer(lib, name: "Bad").run([badZip]) }

    // Unwrap a single top-level folder and ignore __MACOSX / .DS_Store entries.
    let wavData = try Data(contentsOf: src.appending(path: "extra.wav"))
    let finderZip = src.deletingLastPathComponent().appending(path: "finder.zip")
    try PackArchive.writeZip([
      ("__MACOSX/Pack/._extra.wav", Data([0, 1, 2])),
      ("Pack/.DS_Store", Data([0, 1])),
      ("Pack/小音_プログラムの起動.wav", wavData),
    ]).write(to: finderZip)
    let fromFinder = try Importer(lib, name: "FinderPack").run([finderZip])
    defer { try? FileManager.default.removeItem(at: fromFinder.stage) }
    #expect(fromFinder.pack.labels.count == 1)
    #expect(fromFinder.pack.paths(.launch).count == 1)
  }
}

@Test func bluetoothLeadIn() throws {
  try withSource { _, src in
    for channels: UInt32 in [1, 2] {
      let url = src.appending(path: "voice-\(channels).aiff")
      let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: channels)!
      let input = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4800)!
      input.frameLength = 4800
      for c in 0..<Int(channels) {
        for i in 0..<4800 { input.floatChannelData![c][i] = c == 0 ? 0.5 : -0.5 }
      }
      try AVAudioFile(forWriting: url, settings: fmt.settings).write(from: input)
      let source = try AVAudioFile(forReading: url)
      let original = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: 4800)!
      try source.read(into: original)
      let delay = Output.startupDelay(transport: kAudioDeviceTransportTypeBluetooth, running: false)
      let lead = Int((fmt.sampleRate * delay).rounded())
      let data = try BluetoothAudio.paddedWave(url, delay: delay)
      let player = try AVAudioPlayer(data: data)
      #expect(abs(player.duration - (delay + 0.1)) < 0.001)
      let padded = src.appending(path: "padded-\(channels).wav")
      try data.write(to: padded)
      let file = try AVAudioFile(forReading: padded)
      #expect(file.length == lead + 4800)
      let result = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096)!
      var decoded = Array(repeating: [Float](), count: Int(channels))
      while file.framePosition < file.length {
        try file.read(into: result)
        try #require(result.frameLength > 0)
        for c in decoded.indices {
          decoded[c] += Array(UnsafeBufferPointer(start: result.floatChannelData![c], count: Int(result.frameLength)))
        }
      }
      for c in decoded.indices {
        let samples = decoded[c]
        try #require(samples.count == lead + 4800)
        #expect((0...lead).allSatisfy { samples[$0] == 0 })
        #expect(samples[lead + 360] == (c == 0 ? 0.25 : -0.25))
        let reference = original.floatChannelData![c]
        #expect((720..<4800).allSatisfy { samples[lead + $0] == reference[$0] })
      }
    }
  }
}
