import AppKit

func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255)/255, green: CGFloat((hex >> 8) & 255)/255,
            blue: CGFloat(hex & 255)/255, alpha: 1)
}

func drawIcon(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let canvas = context.cgContext
    let scale = CGFloat(pixels)/1024
    canvas.scaleBy(x: scale, y: scale)
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 190, yRadius: 190)
    canvas.saveGState()
    canvas.setShadow(offset: CGSize(width: 0, height: -12*scale), blur: 23*scale,
                     color: NSColor.black.withAlphaComponent(0.26).cgColor)
    color(0x16202E).setFill()
    body.fill()
    canvas.restoreGState()
    NSGradient(starting: color(0x121C28), ending: color(0x30405A))!.draw(in: body, angle: 90)
    NSColor.white.withAlphaComponent(0.12).setStroke()
    body.lineWidth = 4
    body.stroke()
    let values: [(CGFloat, CGFloat, Int, Int)] = [
        (288, 236, 0x0ABBA7, 0x66EED2),
        (460, 384, 0xE8673D, 0xFFB577),
        (632, 531, 0x5072EA, 0xA3B5FF)
    ]
    for (x,h,bottom,top) in values {
        canvas.saveGState()
        canvas.translateBy(x: x, y: 306)
        canvas.rotate(by: -.pi/15)
        let pill = NSBezierPath(roundedRect: NSRect(x: -64, y: -64, width: 128, height: h), xRadius: 64, yRadius: 64)
        NSGradient(starting: color(bottom), ending: color(top))!.draw(in: pill, angle: 90)
        NSColor.white.withAlphaComponent(0.20).setStroke()
        pill.lineWidth = 3
        pill.stroke()
        canvas.restoreGState()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for size in [16,32,128,256,512] {
    for density in [1,2] {
        let suffix = density == 1 ? "" : "@2x"
        let file = dir.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try drawIcon(pixels: size*density).write(to: file)
    }
}
