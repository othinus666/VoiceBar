// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "VoiceBar", platforms: [.macOS(.v14)],
  targets: [
    .executableTarget(name: "VoiceBar"),
    .testTarget(name: "VoiceBarTests", dependencies: ["VoiceBar"]),
  ])
