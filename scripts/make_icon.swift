// Draws the app icon and writes an .iconset folder. Usage: swift make_icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let transform = NSAffineTransform()
    transform.scale(by: CGFloat(pixels) / 1024)
    transform.concat()

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(colors: [NSColor(srgbRed: 0.98, green: 0.73, blue: 0.62, alpha: 1),
                        NSColor(srgbRed: 0.62, green: 0.36, blue: 0.66, alpha: 1),
                        NSColor(srgbRed: 0.16, green: 0.13, blue: 0.34, alpha: 1)])!.draw(in: tile, angle: -90)
    tile.addClip()

    // The expanded notch, hanging from the top of the tile.
    NSColor.black.setFill()
    NSBezierPath(roundedRect: NSRect(x: 212, y: 400, width: 600, height: 600), xRadius: 84, yRadius: 84).fill()
    NSColor(white: 0.16, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: 486, y: 830, width: 52, height: 52)).fill()

    for (y, width, color) in [(700.0, 400.0, NSColor(white: 1, alpha: 0.35)),
                              (592.0, 460.0, NSColor(white: 1, alpha: 1)),
                              (484.0, 330.0, NSColor(white: 1, alpha: 0.55))] {
        color.setFill()
        NSBezierPath(roundedRect: NSRect(x: 282, y: y, width: width, height: 52), xRadius: 26, yRadius: 26).fill()
    }
    NSColor(srgbRed: 1, green: 0.84, blue: 0.04, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 282, y: 592, width: 190, height: 52), xRadius: 26, yRadius: 26).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
    try draw(points).write(to: out.appendingPathComponent("icon_\(points)x\(points).png"))
    try draw(points * 2).write(to: out.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
