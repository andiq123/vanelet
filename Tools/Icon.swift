import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let n = size * scale
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(n) / 1024, y: CGFloat(n) / 1024)
    let tile = NSBezierPath(
      roundedRect: NSRect(x: 96, y: 96, width: 832, height: 832),
      xRadius: 192, yRadius: 192)
    NSGradient(
      starting: NSColor(srgbRed: 0.02, green: 0.10, blue: 0.18, alpha: 1),
      ending: NSColor(srgbRed: 0.04, green: 0.32, blue: 0.42, alpha: 1))!.draw(in: tile, angle: 80)
    ctx.translateBy(x: 512, y: 512)
    for _ in 0..<6 {
      let blade = NSBezierPath()
      blade.move(to: NSPoint(x: -30, y: 90))
      blade.curve(
        to: NSPoint(x: 95, y: 322), controlPoint1: NSPoint(x: -48, y: 216),
        controlPoint2: NSPoint(x: 4, y: 301))
      blade.curve(
        to: NSPoint(x: 258, y: 175), controlPoint1: NSPoint(x: 172, y: 331),
        controlPoint2: NSPoint(x: 271, y: 219))
      blade.curve(
        to: NSPoint(x: 48, y: 84), controlPoint1: NSPoint(x: 254, y: 121),
        controlPoint2: NSPoint(x: 134, y: 173))
      blade.close()
      NSGradient(
        starting: .systemTeal, ending: NSColor(srgbRed: 0.68, green: 1, blue: 0.92, alpha: 1))!
        .draw(in: blade, angle: 70)
      ctx.rotate(by: .pi / 3)
    }
    NSColor.white.setFill()
    NSBezierPath(ovalIn: NSRect(x: -68, y: -68, width: 136, height: 136)).fill()
    NSGraphicsContext.current = nil
    let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
    try bitmap.representation(using: .png, properties: [:])!.write(
      to: folder.appendingPathComponent(name))
  }
}
