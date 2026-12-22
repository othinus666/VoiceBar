import AVFoundation
import CryptoKit
import Darwin

struct Failure: LocalizedError {
  let errorDescription: String?
  init(_ reason: String) { errorDescription = reason }
}

struct Library: Sendable {
  let root: URL
  init(root: URL = URL.applicationSupportDirectory.appending(path: "VoiceBar")) { self.root = root }
  var settings: URL { root.appending(path: "policy.json") }
  var characters: URL { root.appending(path: "Characters") }
  func folder(_ id: UUID) -> URL { characters.appending(path: id.uuidString) }
  func prepare() throws {
    try FileManager.default.createDirectory(at: characters, withIntermediateDirectories: true)
    for item in try FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil)
    where item.lastPathComponent.hasPrefix("stage-") {
      try FileManager.default.removeItem(at: item)
    }
  }
  func read() throws -> [Pack] {
    try FileManager.default.contentsOfDirectory(at: characters, includingPropertiesForKeys: nil).map
    {
      let pack = try JSONDecoder().decode(
        Pack.self, from: Data(contentsOf: $0.appending(path: "manifest.json")))
      guard pack.id.uuidString == $0.lastPathComponent, pack.schemaVersion == 1,
        pack.labels.keys.allSatisfy({ Self.safe($0) }),
        pack.events.values.joined().allSatisfy({ pack.labels[$0] != nil })
      else { throw Failure("角色索引损坏") }
      return pack
    }.sorted { $0.displayName < $1.displayName }
  }
  static func safe(_ path: String) -> Bool {
    !path.hasPrefix("/") && !path.contains("\\") && !path.contains(":")
      && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
        !$0.isEmpty && $0 != "." && $0 != ".."
      }
  }
  func save(_ pack: Pack, stage: URL? = nil) throws {
    let target = folder(pack.id)
    try JSONEncoder().encode(pack).write(
      to: (stage ?? target).appending(path: "manifest.json"), options: .atomic)
    if let stage { try FileManager.default.moveItem(at: stage, to: target) }
  }
  func clear() throws {
    let fm = FileManager.default
    var failures = [String]()
    for url in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
    where ["Characters", "policy.json"].contains(url.lastPathComponent)
      || url.lastPathComponent.hasPrefix("stage-")
    {
      do { try fm.removeItem(at: url) } catch {
        failures.append(url.lastPathComponent + " " + error.localizedDescription)
      }
    }
    guard failures.isEmpty else { throw Failure(failures.joined(separator: "\n")) }
    try prepare()
  }
}
struct Draft {
  var pack: Pack
  let stage: URL
  var notes = [String]()
}
private struct Manifest: Decodable {
  let schemaVersion: Int
  let displayName: String
  let events: [String: [String]]
  let labels: [String: String]?
  let fallback: [Event]?
  let firstOnly: [Event]?
}
private struct Scheme: Decodable {
  let format: Int
  let name: String
  let events: [String: [String]]
  static let keys: [String: Event] = [
    "startup": .welcome, "login": .welcome, "sleep": .sleep, "lock": .lock, "unlock": .unlock,
    "device_connect": .mount, "device_disconnect": .remove, "battery_low": .low,
    "battery_critical": .critical, "power_connected": .ac, "power_disconnected": .battery,
    "exclamation": .warning, "critical_stop": .error, "program_error": .error,
    "question": .approval, "notification": .notice, "new_mail": .mail, "message": .phone,
    "print_complete": .end, "empty_trash": .trash, "app_open": .launch, "app_close": .quit,
  ]
}

final class Importer {
  private var draft: Draft
  private var files = [String: String](), hashes = [SHA256.Digest: String]()
  private var names = Set<String>()
  private var count = 0, remaining = 256 * 1024 * 1024, entries = 0
  private var manifest: Manifest?
  private var compatibility = false

  private let libraryRoot: URL

  init(_ library: Library, name: String) {
    let id = UUID()
    libraryRoot = library.root
    draft = Draft(
      pack: Pack(id: id, displayName: name),
      stage: library.root.appending(path: "stage-" + id.uuidString))
  }
  func run(_ urls: [URL], characterName: String? = nil) throws -> Draft {
    if let characterName, Pack.cleanName(characterName).isEmpty { throw Failure("请输入角色名称") }
    let fm = FileManager.default
    try fm.createDirectory(
      at: draft.stage.appending(path: "Audio"), withIntermediateDirectories: true)
    var zipStages = [URL]()
    defer { for dir in zipStages { try? fm.removeItem(at: dir) } }
    do {
      for url in urls {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        if url.pathExtension.lowercased() == "zip" {
          let extracted = libraryRoot.appending(path: "stage-zip-" + UUID().uuidString)
          zipStages.append(extracted)
          try PackArchive.extract(url, to: extracted)
          try visit(AT_FDCWD, extracted.path, "", 0)
        } else {
          try visit(AT_FDCWD, url.path, "", 0)
        }
      }
      guard !files.isEmpty else { throw Failure("未找到 WAV、AIFF 或 AIF") }
      if let manifest {
        guard manifest.schemaVersion == 1 else { throw Failure("未知清单版本") }
        draft.pack.displayName = String(manifest.displayName.prefix(60))
        for key in manifest.events.keys.sorted(by: {
          ($0 == "startup" ? 0 : 1, $0) < ($1 == "startup" ? 0 : 1, $1)
        }) {
          let paths = manifest.events[key] ?? []
          let event = compatibility ? Scheme.keys[key] : Event(rawValue: key)
          if event == nil { draft.notes.append("未分配事件 " + String(key.prefix(50))) }
          for path in paths {
            guard Library.safe(path) else { throw Failure("清单路径越界") }
            guard let local = files[path] else {
              if compatibility { continue }
              throw Failure("清单文件不存在")
            }
            if let event {
              bind(event.id, local)
              if compatibility { draft.pack.firstOnly.insert(event) }
            }
          }
        }
        if let labels = manifest.labels {
          for (origPath, label) in labels where Library.safe(origPath) {
            if let local = files[origPath], !label.isEmpty {
              draft.pack.labels[local] = label
            }
          }
        }
        if let fallback = manifest.fallback { draft.pack.fallback.formUnion(fallback) }
        if let firstOnly = manifest.firstOnly { draft.pack.firstOnly.formUnion(firstOnly) }
      } else {
        for (path, local) in files {
          let matches = Event.match((path as NSString).deletingPathExtension)
          if matches.count > 1 { draft.notes.append("多项匹配 " + path) }
          for event in matches { bind(event.id, local) }
        }
      }
      // An explicitly chosen name takes precedence over folder and manifest names.
      draft.pack.displayName = Pack.cleanName(characterName ?? draft.pack.displayName)
      return draft
    } catch {
      try? fm.removeItem(at: draft.stage)
      throw error
    }
  }
  private func bind(_ key: String, _ local: String) {
    if draft.pack.events[key]?.contains(local) != true {
      draft.pack.events[key, default: []].append(local)
    }
  }
  // Descend from the open directory descriptor. No path from a manifest is ever opened.
  private func visit(_ parent: Int32, _ name: String, _ prefix: String, _ depth: Int) throws {
    entries += 1
    guard depth <= 8, entries <= 1024 else { throw Failure("目录过深或条目过多") }
    var before = stat()
    guard fstatat(parent, name, &before, AT_SYMLINK_NOFOLLOW) == 0,
      [S_IFREG, S_IFDIR].contains(before.st_mode & S_IFMT)
    else { throw Failure("拒绝链接或特殊文件") }
    let fd = openat(parent, name, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY)
    guard fd >= 0 else { throw Failure("无法安全打开文件或存在链接 (\(errno)) \(name)") }
    defer { close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_dev == before.st_dev, info.st_ino == before.st_ino else {
      throw Failure("文件状态已改变")
    }
    let leaf = (name as NSString).lastPathComponent.precomposedStringWithCanonicalMapping
    let path = prefix + leaf
    if info.st_mode & S_IFMT == S_IFDIR {
      guard let dir = fdopendir(dup(fd)) else { throw Failure("无法列出目录") }
      defer { closedir(dir) }
      while true {
        errno = 0
        guard let item = readdir(dir) else {
          if errno != 0 { throw Failure("目录读取失败") }
          break
        }
        let child = withUnsafeBytes(of: &item.pointee.d_name) {
          String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        if [".", "..", ".DS_Store"].contains(child) { continue }
        try visit(fd, child, depth == 0 ? "" : path + "/", depth + 1)
      }
      return
    }
    count += 1
    guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, count <= 500,
      info.st_size > 0, info.st_size <= remaining, Library.safe(path),
      files[path] == nil
    else { throw Failure("重复路径、特殊文件或超出 500 文件 / 256 MiB 限制") }
    let ext = (leaf as NSString).pathExtension.lowercased()
    let isManifest =
      ["manifest.json", "scheme.json"].contains(path) && manifest == nil && info.st_size <= 524288
    guard isManifest || ["wav", "aif", "aiff"].contains(ext) else {
      throw Failure("不支持的文件 " + leaf)
    }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
    remaining -= Int(info.st_size)
    if isManifest {
      guard let data = try handle.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size
      else { throw Failure("清单读取不完整") }
      if path == "scheme.json" {
        let scheme = try JSONDecoder().decode(Scheme.self, from: data)
        manifest = Manifest(
          schemaVersion: scheme.format, displayName: scheme.name, events: scheme.events,
          labels: nil, fallback: nil, firstOnly: nil)
        compatibility = true
      } else {
        manifest = try JSONDecoder().decode(Manifest.self, from: data)
      }
      return
    }
    guard let data = try handle.read(upToCount: 12), data.count == 12 else {
      throw Failure("无效文件头")
    }
    let header = String(decoding: data.prefix(4), as: UTF8.self)
    let type = String(decoding: data.dropFirst(8).prefix(4), as: UTF8.self)
    guard
      (header == "RIFF" && type == "WAVE") || (header == "FORM" && ["AIFF", "AIFC"].contains(type))
    else { throw Failure("无效音频 " + leaf) }
    let local = "Audio/" + UUID().uuidString + "." + ext
    let target = draft.stage.appending(path: local)
    try data.write(to: target, options: .withoutOverwriting)
    var digest = SHA256()
    digest.update(data: data)
    let writer = try FileHandle(forWritingTo: target)
    try writer.seekToEnd()
    var left = Int(info.st_size) - 12
    while left > 0 {
      guard let chunk = try handle.read(upToCount: min(left, 65536)), !chunk.isEmpty else {
        throw Failure("音频读取不完整")
      }
      try writer.write(contentsOf: chunk)
      digest.update(data: chunk)
      left -= chunk.count
    }
    try writer.close()
    guard try handle.read(upToCount: 1) == nil else { throw Failure("导入时文件改变") }
    let hash = digest.finalize()
    if let existing = hashes[hash] {
      try FileManager.default.removeItem(at: target)
      files[path] = existing
      draft.notes.append("内容重复，合并 " + leaf)
      return
    }
    try autoreleasepool {
      let audio = try AVAudioFile(forReading: target)
      let fmt = audio.processingFormat
      guard (1...2).contains(fmt.channelCount), (8000...192000).contains(fmt.sampleRate),
        audio.length > 0, Double(audio.length) <= 15 * fmt.sampleRate,
        let buffer = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4096)
      else { throw Failure("仅支持 15 秒内单声道或立体声 " + leaf) }
      var frames: Int64 = 0
      repeat {
        try audio.read(
          into: buffer, frameCount: AVAudioFrameCount(min(4096, audio.length - frames)))
        frames += Int64(buffer.frameLength)
        guard Double(frames) <= fmt.sampleRate * 15 else { throw Failure("音频过长") }
      } while buffer.frameLength > 0 && frames < audio.length
      guard frames == audio.length else { throw Failure("音频截断") }
    }
    if !names.insert((leaf as NSString).deletingPathExtension.lowercased()).inserted {
      draft.notes.append("同名不同内容 " + path)
    }
    hashes[hash] = local
    files[path] = local
    draft.pack.labels[local] = path
  }
}
