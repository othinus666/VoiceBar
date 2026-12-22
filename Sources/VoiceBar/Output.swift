import AVFoundation
import CoreAudio

struct Output: Equatable {
  var uid = "", name = "未知输出", headphones = false
  var device: UInt32 = 0, streams: [UInt32] = []
  var reason = "正在识别输出"
  static let system = AudioObjectID(kAudioObjectSystemObject)
  static func address(_ key: UInt32, _ scope: UInt32 = kAudioObjectPropertyScopeGlobal)
    -> AudioObjectPropertyAddress
  {
    .init(mSelector: key, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }
  static func number(
    _ object: UInt32, _ key: UInt32, _ scope: UInt32 = kAudioObjectPropertyScopeGlobal
  ) -> UInt32 {
    var addr = address(key, scope)
    var size: UInt32 = 4
    var value: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size == 4,
      AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value) == noErr
    else { return 0 }
    return value
  }
  static func string(_ device: UInt32, _ key: UInt32) -> String? {
    var addr = address(key)
    var size = UInt32(MemoryLayout<CFString>.size)
    var value: Unmanaged<CFString>?
    guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr else {
      return nil
    }
    return value?.takeRetainedValue() as String?
  }
  static func ids(
    _ object: UInt32, _ key: UInt32, _ scope: UInt32 = kAudioObjectPropertyScopeGlobal
  ) -> [UInt32] {
    var addr = address(key, scope)
    var bytes: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &bytes) == noErr,
      bytes > 0, bytes % 4 == 0
    else { return [] }
    var result = [UInt32](repeating: 0, count: Int(bytes / 4))
    guard AudioObjectGetPropertyData(object, &addr, 0, nil, &bytes, &result) == noErr,
      bytes % 4 == 0, bytes <= result.count * 4
    else { return [] }
    return Array(result.prefix(Int(bytes / 4)))
  }
  static func rejection(transport: UInt32, terminals: [UInt32]) -> String? {
    switch transport {
    case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate:
      return "虚拟或多输出设备"
    case kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeHDMI:
      return "显示器输出"
    case kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeBluetooth,
      kAudioDeviceTransportTypeBluetoothLE, kAudioDeviceTransportTypeUSB:
      break
    default: return "其他音频端口"
    }
    guard !terminals.isEmpty else { return "没有可验证的输出流" }
    // Core Audio can also expose numeric USB Audio terminal types.
    let safe: Set<UInt32> = [kAudioStreamTerminalTypeHeadphones, 0x0302, 0x0402]
    if terminals.allSatisfy(safe.contains) { return nil }
    if terminals.contains(kAudioStreamTerminalTypeSpeaker) || terminals.contains(0x0301) {
      return "系统标记为扬声器"
    }
    return "普通音频端口"
  }
  private static func describe(_ d: UInt32) -> Self? {
    guard d != 0, number(d, kAudioDevicePropertyDeviceIsAlive) == 1 else { return nil }
    let streams = ids(d, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
    guard !streams.isEmpty else { return nil }
    let uid = string(d, kAudioDevicePropertyDeviceUID) ?? ""
    let reason =
      uid.isEmpty
      ? "未知设备"
      : rejection(
        transport: number(d, kAudioDevicePropertyTransportType),
        terminals: streams.map { number($0, kAudioStreamPropertyTerminalType) })
    return Self(
      uid: uid, name: string(d, kAudioObjectPropertyName) ?? "未知输出", headphones: reason == nil,
      device: d, streams: streams, reason: reason ?? "")
  }
  static func available() -> [Self] {
    ids(system, kAudioHardwarePropertyDevices).compactMap(describe).sorted {
      if $0.headphones != $1.headphones { return $0.headphones }
      return $0.name.localizedStandardCompare($1.name) == .orderedAscending
    }
  }
  static func current() -> Self {
    describe(number(system, kAudioHardwarePropertyDefaultOutputDevice)) ?? Self()
  }
  static func startupDelay(transport: UInt32, running: Bool) -> TimeInterval {
    guard !running else { return 0 }
    switch transport {
    case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
      return 0.15
    default: return 0
    }
  }
  var startupDelay: TimeInterval {
    Self.startupDelay(
      transport: Self.number(device, kAudioDevicePropertyTransportType),
      running: Self.number(device, kAudioDevicePropertyDeviceIsRunningSomewhere) != 0)
  }
}

@MainActor
final class RouteMonitor {
  var listeners = [(UInt32, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)]()
  private var version = 0
  func stop() {
    version += 1
    for (object, var addr, block) in listeners {
      AudioObjectRemovePropertyListenerBlock(object, &addr, .main, block)
    }
    listeners.removeAll()
  }
  func start(_ output: Output, others: [Output] = [], changed: @escaping @MainActor () -> Void)
    -> Bool
  {
    stop()
    let ticket = version
    let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
      MainActor.assumeIsolated { if self?.version == ticket { changed() } }
    }
    var ok = true
    func listen(
      _ object: UInt32, _ key: UInt32, _ scope: UInt32 = kAudioObjectPropertyScopeGlobal,
      optional: Bool = false
    ) {
      var addr = Output.address(key, scope)
      if optional && !AudioObjectHasProperty(object, &addr) { return }
      if AudioObjectAddPropertyListenerBlock(object, &addr, .main, block) == noErr {
        listeners.append((object, addr, block))
      } else {
        ok = false
      }
    }
    listen(Output.system, kAudioHardwarePropertyDefaultOutputDevice)
    listen(Output.system, kAudioHardwarePropertyDevices)
    for output in [output] + others where output.device != 0 {
      listen(output.device, kAudioDevicePropertyDeviceIsAlive)
      listen(
        output.device, kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput,
        optional: true)
      listen(output.device, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
      for stream in output.streams { listen(stream, kAudioStreamPropertyTerminalType) }
    }
    return ok
  }
}

struct Request {
  let event: Event
  let entity: String
  var preview: String?
  let time = ContinuousClock.now
}

// Keep the lead-in and speech in one stream so there is no device restart between them.
enum BluetoothAudio {
  static func paddedWave(_ url: URL, delay: TimeInterval) throws -> Data {
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: true)
    let format = file.processingFormat
    let rate = format.sampleRate
    let channels = Int(format.channelCount)
    guard (8000...192000).contains(rate), (1...2).contains(channels),
      file.length > 0, Double(file.length) <= 15 * rate, (0...1).contains(delay),
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)
    else { throw Failure("无法预热音频") }
    let fade = min(Int(file.length), Int(rate * 0.015))
    // In-memory IEEE float WAVE, with interleaved little-endian samples.
    let lead = Int((rate * delay).rounded())
    let stride = channels * MemoryLayout<Float>.size
    let frames = Int(file.length)
    let bytes = (lead + frames) * stride
    var data = Data(capacity: 44 + bytes)
    func append<T: FixedWidthInteger>(_ value: T) {
      withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    data.append(contentsOf: "RIFF".utf8)
    append(UInt32(36 + bytes))
    data.append(contentsOf: "WAVEfmt ".utf8)
    append(UInt32(16))
    append(UInt16(3))
    append(UInt16(channels))
    append(UInt32(rate.rounded()))
    append(UInt32(rate.rounded()) * UInt32(stride))
    append(UInt16(stride))
    append(UInt16(32))
    data.append(contentsOf: "data".utf8)
    append(UInt32(bytes))
    data.append(Data(count: lead * stride))
    var offset = 0
    while offset < frames {
      try file.read(into: buffer, frameCount: AVAudioFrameCount(min(4096, frames - offset)))
      let count = Int(buffer.frameLength)
      guard count > 0, let samples = buffer.floatChannelData?[0] else {
        throw Failure("音频读取不完整")
      }
      for frame in 0..<min(count, max(0, fade - offset)) {
        let gain = Float(offset + frame) / Float(fade)
        for channel in 0..<channels { samples[frame * channels + channel] *= gain }
      }
      withExtendedLifetime(buffer) {
        data.append(contentsOf: UnsafeRawBufferPointer(start: samples, count: count * stride))
      }
      offset += count
    }
    return data
  }
}

@MainActor
final class Speaker: NSObject, AVAudioPlayerDelegate {
  var player: AVAudioPlayer?
  var pending: Request?
  var finish: () -> Void = {}
  func stop() {
    pending = nil
    player?.delegate = nil
    player?.stop()
    player = nil
  }
  func play(_ url: URL, volume: Double, output: Output, strict: Bool) throws {
    // Preparing our own player can make an idle device appear busy.
    let delay = output.startupDelay
    let uid = strict ? output.uid : nil
    let next: AVAudioPlayer
    if delay > 0,
      let padded = try? BluetoothAudio.paddedWave(url, delay: delay),
      let warmed = try? AVAudioPlayer(data: padded) {
      next = warmed
    } else {
      next = try AVAudioPlayer(contentsOf: url)
    }
    next.volume = Float(volume)
    next.delegate = self
    if let uid {
      next.currentDevice = uid
      guard next.currentDevice == uid else { throw Failure("无法绑定耳机") }
    }
    guard next.prepareToPlay() else { throw Failure("播放准备失败") }
    if let uid {
      let actual = Output.current()
      guard actual.headphones, actual.uid == uid, next.currentDevice == uid else {
        throw Failure("耳机输出已改变")
      }
    }
    guard next.play() else { throw Failure("播放失败") }
    player = next
  }
  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    let id = ObjectIdentifier(player)
    Task { @MainActor in
      guard let actual = self.player, ObjectIdentifier(actual) == id else { return }
      self.player = nil
      self.finish()
    }
  }
}
