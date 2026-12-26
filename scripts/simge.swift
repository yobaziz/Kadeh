// Uygulama simgesini çizer: swift scripts/simge.swift scripts/Kadeh.icns
import AppKit

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: Double(pixels) / 1024, y: Double(pixels) / 1024)
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(red: 0.20, green: 0.07, blue: 0.13, alpha: 1), ending: NSColor(red: 0.47, green: 0.11, blue: 0.24, alpha: 1))!.draw(in: tile, angle: 90)

    // Kadehin gövdesi: ağzı 340...684, dibi 440
    func bowl() -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 352, y: 800))
        path.curve(to: NSPoint(x: 512, y: 430), controlPoint1: NSPoint(x: 310, y: 570), controlPoint2: NSPoint(x: 380, y: 430))
        path.curve(to: NSPoint(x: 672, y: 800), controlPoint1: NSPoint(x: 644, y: 430), controlPoint2: NSPoint(x: 714, y: 570))
        path.close()
        return path
    }
    NSGraphicsContext.saveGraphicsState()
    bowl().addClip()
    NSColor.white.withAlphaComponent(0.14).setFill()
    NSRect(x: 0, y: 0, width: 1024, height: 1024).fill()
    NSColor(red: 0.95, green: 0.30, blue: 0.42, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 1024, height: 640).fill()
    NSGraphicsContext.restoreGraphicsState()
    NSColor(white: 1, alpha: 0.96).set()
    let outline = bowl()
    outline.lineWidth = 26
    outline.lineJoinStyle = .round
    outline.stroke()
    NSBezierPath(rect: NSRect(x: 499, y: 250, width: 26, height: 185)).fill()
    NSBezierPath(roundedRect: NSRect(x: 392, y: 228, width: 240, height: 28), xRadius: 14, yRadius: 14).fill()
    return rep.representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appending(path: "Kadeh-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let tool = try Process.run(URL(filePath: "/usr/bin/iconutil"), arguments: ["-c", "icns", "-o", CommandLine.arguments[1], set.path])
tool.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(tool.terminationStatus)
