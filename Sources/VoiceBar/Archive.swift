import Compression
import Foundation

enum PackArchive {
  private static let maxEntries = 1024
  private static let maxFiles = 501
  private static let maxBytes = 256 * 1024 * 1024

  private static let crcTable: [UInt32] = (0..<256).map { i in
    var c = UInt32(i)
    for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1) }
    return c
  }

  static func crc32(_ data: Data) -> UInt32 {
    var crc: UInt32 = 0xFFFFFFFF
    for byte in data {
      crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
    }
    return crc ^ 0xFFFFFFFF
  }

  static func safeFileName(_ name: String) -> String {
    let cleaned = Pack.cleanName(name)
      .replacingOccurrences(of: #"[/\\:*?"<>|]"#, with: "_", options: .regularExpression)
      .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    return cleaned.isEmpty ? "VoiceBar-Character" : cleaned
  }

  private struct ExportManifest: Encodable {
    let schemaVersion = 1
    let displayName: String
    let events: [String: [String]]
    let labels: [String: String]
    let fallback: [Event]
    let firstOnly: [Event]
  }

  static func export(_ pack: Pack, from library: Library, to destination: URL) throws {
    let root = library.folder(pack.id)
    var mapping = [String: String]()
    var used = Set<String>()
    var entries = [(path: String, data: Data)]()
    var exportLabels = [String: String]()

    for local in pack.labels.keys.sorted() {
      guard Library.safe(local) else { throw Failure("角色文件路径无效") }
      let fileURL = root.appending(path: local)
      let data = try Data(contentsOf: fileURL)
      let label = pack.labels[local] ?? (local as NSString).lastPathComponent
      let rawLeaf = (label as NSString).lastPathComponent.precomposedStringWithCanonicalMapping
      let ext = ((local as NSString).pathExtension).lowercased()
      var base = ((rawLeaf as NSString).deletingPathExtension)
        .replacingOccurrences(of: #"[/\\:*?"<>|]"#, with: "_", options: .regularExpression)
        .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
      if base.isEmpty { base = "audio" }
      var candidate = "Audio/\(base).\(ext)"
      var suffix = 2
      while !used.insert(candidate.lowercased()).inserted {
        candidate = "Audio/\(base)-\(suffix).\(ext)"
        suffix += 1
      }
      mapping[local] = candidate
      exportLabels[candidate] = label
      entries.append((candidate, data))
    }

    var exportEvents = [String: [String]]()
    for key in pack.events.keys.sorted() {
      let mapped = (pack.events[key] ?? []).compactMap { mapping[$0] }
      if !mapped.isEmpty { exportEvents[key] = mapped }
    }

    let manifest = ExportManifest(
      displayName: pack.displayName,
      events: exportEvents,
      labels: exportLabels,
      fallback: pack.fallback.sorted { $0.rawValue < $1.rawValue },
      firstOnly: pack.firstOnly.sorted { $0.rawValue < $1.rawValue }
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let manifestData = try encoder.encode(manifest)
    entries.insert(("manifest.json", manifestData), at: 0)

    let archive = try writeZip(entries)
    let access = destination.startAccessingSecurityScopedResource()
    defer { if access { destination.stopAccessingSecurityScopedResource() } }
    try archive.write(to: destination, options: .atomic)
  }

  static func writeZip(_ entries: [(path: String, data: Data)]) throws -> Data {
    var out = Data()
    var central = Data()
    for entry in entries {
      let nameData = Data(entry.path.utf8)
      guard nameData.count <= Int(UInt16.max),
        entry.data.count <= Int(UInt32.max)
      else { throw Failure("导出条目超出 ZIP 限制") }
      let checksum = crc32(entry.data)
      let compressed = deflate(entry.data)
      let useDeflate = compressed != nil && compressed!.count < entry.data.count
      let payload = useDeflate ? compressed! : entry.data
      let method: UInt16 = useDeflate ? 8 : 0
      guard out.count <= Int(UInt32.max) else { throw Failure("导出文件超出 ZIP 限制") }
      let localOffset = UInt32(out.count)

      // Local File Header
      out.appendLE(UInt32(0x04034B50))
      out.appendLE(UInt16(20))       // version needed
      out.appendLE(UInt16(0x0800))   // UTF-8 filename flag
      out.appendLE(method)
      out.appendLE(UInt16(0))        // mod time
      out.appendLE(UInt16(0))        // mod date
      out.appendLE(checksum)
      out.appendLE(UInt32(payload.count))
      out.appendLE(UInt32(entry.data.count))
      out.appendLE(UInt16(nameData.count))
      out.appendLE(UInt16(0))        // extra length
      out.append(nameData)
      out.append(payload)

      // Central Directory Header
      central.appendLE(UInt32(0x02014B50))
      central.appendLE(UInt16(0x0314))  // UNIX + version 2.0
      central.appendLE(UInt16(20))      // version needed
      central.appendLE(UInt16(0x0800))  // UTF-8 filename flag
      central.appendLE(method)
      central.appendLE(UInt16(0))
      central.appendLE(UInt16(0))
      central.appendLE(checksum)
      central.appendLE(UInt32(payload.count))
      central.appendLE(UInt32(entry.data.count))
      central.appendLE(UInt16(nameData.count))
      central.appendLE(UInt16(0))       // extra length
      central.appendLE(UInt16(0))       // comment length
      central.appendLE(UInt16(0))       // disk number
      central.appendLE(UInt16(0))       // internal attrs
      central.appendLE(UInt32(0o100644 << 16))
      central.appendLE(localOffset)
      central.append(nameData)
    }
    guard entries.count <= Int(UInt16.max), out.count <= Int(UInt32.max) else {
      throw Failure("导出条目超出 ZIP 限制")
    }
    let centralOffset = UInt32(out.count)
    out.append(central)

    // End of Central Directory
    out.appendLE(UInt32(0x06054B50))
    out.appendLE(UInt16(0))
    out.appendLE(UInt16(0))
    out.appendLE(UInt16(entries.count))
    out.appendLE(UInt16(entries.count))
    out.appendLE(UInt32(central.count))
    out.appendLE(centralOffset)
    out.appendLE(UInt16(0))
    return out
  }

  static func extract(_ zipURL: URL, to directory: URL) throws {
    let attrs = try FileManager.default.attributesOfItem(atPath: zipURL.path)
    let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
    guard size >= 22, size <= maxBytes else { throw Failure("ZIP 文件无效或超过 256 MiB 限制") }
    let data = try Data(contentsOf: zipURL)
    guard let eocd = findEOCD(in: data) else { throw Failure("无法识别 ZIP 结构") }
    let entryCount = Int(data.readLE16(at: eocd + 10))
    let cdSize = Int(data.readLE32(at: eocd + 12))
    let cdOffset = Int(data.readLE32(at: eocd + 16))
    guard entryCount <= maxEntries, cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= data.count
    else { throw Failure("ZIP 目录超出限制或损坏") }

    struct Item {
      let path: String
      let method: UInt16
      let crc: UInt32
      let compressedSize: Int
      let uncompressedSize: Int
      let localOffset: Int
    }

    var rawItems = [Item]()
    var cursor = cdOffset
    let cdEnd = cdOffset + cdSize
    var totalUncompressed = 0

    for _ in 0..<entryCount {
      guard cursor + 46 <= cdEnd, data.readLE32(at: cursor) == 0x02014B50 else {
        throw Failure("ZIP 中央目录损坏")
      }
      let versionMadeBy = data.readLE16(at: cursor + 4)
      let flags = data.readLE16(at: cursor + 8)
      let method = data.readLE16(at: cursor + 10)
      let crc = data.readLE32(at: cursor + 16)
      let compressedSize = Int(data.readLE32(at: cursor + 20))
      let uncompressedSize = Int(data.readLE32(at: cursor + 24))
      let nameLen = Int(data.readLE16(at: cursor + 28))
      let extraLen = Int(data.readLE16(at: cursor + 30))
      let commentLen = Int(data.readLE16(at: cursor + 32))
      let externalAttr = data.readLE32(at: cursor + 38)
      let localOffset = Int(data.readLE32(at: cursor + 42))
      guard cursor + 46 + nameLen + extraLen + commentLen <= cdEnd else {
        throw Failure("ZIP 条目越界")
      }
      guard (flags & 0x0001) == 0 else { throw Failure("不支持加密的 ZIP 文件") }
      let nameBytes = data[(cursor + 46)..<(cursor + 46 + nameLen)]
      cursor += 46 + nameLen + extraLen + commentLen
      guard let rawName = String(data: nameBytes, encoding: .utf8) else {
        throw Failure("ZIP 文件名编码不受支持")
      }
      let name = rawName.precomposedStringWithCanonicalMapping
      if name.hasSuffix("/") { continue }
      let parts = name.split(separator: "/", omittingEmptySubsequences: false)
      if parts.first == "__MACOSX" || parts.last == ".DS_Store" || (parts.last?.hasPrefix("._") == true) {
        continue
      }
      if (versionMadeBy >> 8) == 3 {
        let mode = (externalAttr >> 16) & 0o170000
        if mode == 0o120000 || (mode != 0 && mode != 0o100000) {
          throw Failure("ZIP 包含链接或特殊文件")
        }
      }
      guard Library.safe(name) else { throw Failure("ZIP 路径越界") }
      guard method == 0 || method == 8 else { throw Failure("不支持的 ZIP 压缩方式") }
      totalUncompressed += uncompressedSize
      guard rawItems.count < maxFiles, totalUncompressed <= maxBytes else {
        throw Failure("ZIP 超出 500 文件 / 256 MiB 限制")
      }
      rawItems.append(
        Item(
          path: name, method: method, crc: crc, compressedSize: compressedSize,
          uncompressedSize: uncompressedSize, localOffset: localOffset))
    }

    guard !rawItems.isEmpty else { throw Failure("ZIP 中没有可导入的文件") }

    // Unwrap a single common top-level directory (e.g. Finder-compressed character folders).
    var stripPrefix = ""
    if let firstRoot = rawItems.first?.path.split(separator: "/").first,
      rawItems.allSatisfy({ $0.path.hasPrefix(firstRoot + "/") })
    {
      let candidate = String(firstRoot) + "/"
      if rawItems.allSatisfy({ Library.safe(String($0.path.dropFirst(candidate.count))) }) {
        stripPrefix = candidate
      }
    }

    let fm = FileManager.default
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    for item in rawItems {
      let rel = stripPrefix.isEmpty ? item.path : String(item.path.dropFirst(stripPrefix.count))
      guard Library.safe(rel) else { throw Failure("ZIP 路径越界") }
      guard item.localOffset >= 0, item.localOffset + 30 <= data.count,
        data.readLE32(at: item.localOffset) == 0x04034B50
      else { throw Failure("ZIP 文件头损坏") }
      let localNameLen = Int(data.readLE16(at: item.localOffset + 26))
      let localExtraLen = Int(data.readLE16(at: item.localOffset + 28))
      let dataStart = item.localOffset + 30 + localNameLen + localExtraLen
      let dataEnd = dataStart + item.compressedSize
      guard dataStart >= 0, dataEnd <= data.count else { throw Failure("ZIP 数据越界") }
      let slice = data[dataStart..<dataEnd]
      let decoded: Data
      if item.method == 0 {
        guard slice.count == item.uncompressedSize else { throw Failure("ZIP 数据长度不匹配") }
        decoded = Data(slice)
      } else {
        guard let inflated = inflate(Data(slice), expectedSize: item.uncompressedSize) else {
          throw Failure("ZIP 解压失败")
        }
        decoded = inflated
      }
      guard crc32(decoded) == item.crc else { throw Failure("ZIP 校验和失败") }
      let outURL = directory.appending(path: rel)
      try fm.createDirectory(
        at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try decoded.write(to: outURL, options: .withoutOverwriting)
    }
  }

  private static func findEOCD(in data: Data) -> Int? {
    let minOffset = max(0, data.count - 65557)
    var i = data.count - 22
    while i >= minOffset {
      if data.readLE32(at: i) == 0x06054B50 {
        let commentLen = Int(data.readLE16(at: i + 20))
        if i + 22 + commentLen == data.count { return i }
      }
      i -= 1
    }
    return nil
  }

  private static func deflate(_ input: Data) -> Data? {
    guard !input.isEmpty else { return Data() }
    let capacity = max(64, input.count + 64)
    var dst = Data(count: capacity)
    let written = input.withUnsafeBytes { srcBuf -> Int in
      guard let src = srcBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
      return dst.withUnsafeMutableBytes { dstBuf -> Int in
        guard let out = dstBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        return compression_encode_buffer(out, capacity, src, input.count, nil, COMPRESSION_ZLIB)
      }
    }
    guard written > 0 else { return nil }
    dst.count = written
    return dst
  }

  private static func inflate(_ input: Data, expectedSize: Int) -> Data? {
    guard expectedSize >= 0 else { return nil }
    if expectedSize == 0 { return Data() }
    var dst = Data(count: expectedSize)
    let written = input.withUnsafeBytes { srcBuf -> Int in
      guard let src = srcBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
      return dst.withUnsafeMutableBytes { dstBuf -> Int in
        guard let out = dstBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        return compression_decode_buffer(out, expectedSize, src, input.count, nil, COMPRESSION_ZLIB)
      }
    }
    guard written == expectedSize else { return nil }
    return dst
  }
}

private extension Data {
  mutating func appendLE(_ value: UInt16) {
    var v = value.littleEndian
    Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
  }
  mutating func appendLE(_ value: UInt32) {
    var v = value.littleEndian
    Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
  }
  func readLE16(at offset: Int) -> UInt16 {
    UInt16(self[offset]) | (UInt16(self[offset + 1]) << 8)
  }
  func readLE32(at offset: Int) -> UInt32 {
    UInt32(self[offset])
      | (UInt32(self[offset + 1]) << 8)
      | (UInt32(self[offset + 2]) << 16)
      | (UInt32(self[offset + 3]) << 24)
  }
}
