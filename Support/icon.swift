// Draws the app icon: `swift Support/icon.swift out.png`
import AppKit

let size = 1024.0
let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4,
                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)

func color(_ hex: Int) -> NSColor {
    NSColor(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1)
}
func pill(_ rect: NSRect) -> NSBezierPath {
    let radius = min(rect.width, rect.height) / 2
    return NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
NSGradient(starting: color(0xFF5A36), ending: color(0xFF9F2E))!.draw(in: body, angle: 90)

// Three faders at different levels.
for (x, level) in [(312.0, 0.35), (512.0, 0.78), (712.0, 0.52)] {
    let bottom = 270.0, height = 484.0, knob = bottom + height * level
    NSColor.white.withAlphaComponent(0.35).setFill()
    pill(NSRect(x: x - 24, y: bottom, width: 48, height: height)).fill()
    NSColor.white.setFill()
    pill(NSRect(x: x - 24, y: bottom, width: 48, height: knob - bottom)).fill()
    pill(NSRect(x: x - 72, y: knob - 48, width: 144, height: 96)).fill()
}

try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
