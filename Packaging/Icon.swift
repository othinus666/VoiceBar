import AppKit

// Rasterize the supplied vector at build time. No runtime rendering loop.
let folder = URL(filePath: CommandLine.arguments[1])
let icon = NSImage(contentsOfFile: "Packaging/Assets.xcassets/VoiceBarTemplate.imageset/VoiceBarTemplate.svg")!
for edge in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let size = edge * scale
    let n = CGFloat(size)
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let shape = NSBezierPath(
      roundedRect: NSRect(x: n * 0.09, y: n * 0.09, width: n * 0.82, height: n * 0.82),
      xRadius: n * 0.19, yRadius: n * 0.19)
    let light = NSColor(srgbRed: 1, green: 0.62, blue: 0.72, alpha: 1)
    let dark = NSColor(srgbRed: 0.81, green: 0.12, blue: 0.43, alpha: 1)
    NSGradient(starting: light, ending: dark)!.draw(in: shape, angle: -75)
    NSGraphicsContext.current!.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
    icon.draw(in: NSRect(x: n * 0.2, y: n * 0.18, width: n * 0.6, height: n * 0.6))
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: n, height: n).fill(using: .sourceIn)
    NSGraphicsContext.current!.cgContext.endTransparencyLayer()
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(edge)x\(edge)" + (scale == 2 ? "@2x" : "") + ".png"
    try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
  }
}
