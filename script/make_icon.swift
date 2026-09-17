import AppKit

// Original curve artwork. No SF Symbol is extracted into the application icon.
let output = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: output, withIntermediateDirectories: true)
for size in [16, 32, 64, 128, 256, 512, 1024] {
    let canvas = NSImage(size: NSSize(width: size, height: size))
    canvas.lockFocus()
    let bounds = NSRect(x: 0, y: 0, width: size, height: size)
    NSColor(calibratedRed: 0.07, green: 0.43, blue: 0.98, alpha: 1).setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: Double(size) * 0.06, dy: Double(size) * 0.06), xRadius: Double(size) * 0.20, yRadius: Double(size) * 0.20).fill()
    let scale = Double(size)
    let points = [(0.24, 0.30), (0.43, 0.36), (0.61, 0.52), (0.76, 0.74)]
        .map { NSPoint(x: $0.0 * scale, y: $0.1 * scale) }
    let area = NSBezierPath()
    area.move(to: NSPoint(x: points[0].x, y: scale * 0.24))
    for point in points { area.line(to: point) }
    area.line(to: NSPoint(x: points.last!.x, y: scale * 0.24)); area.close()
    NSColor.white.withAlphaComponent(0.16).setFill(); area.fill()
    let curve = NSBezierPath()
    curve.move(to: points[0])
    for point in points.dropFirst() { curve.line(to: point) }
    curve.lineWidth = scale * 0.037
    curve.lineCapStyle = .round; curve.lineJoinStyle = .round
    NSColor.white.setStroke(); curve.stroke()
    NSColor.white.setFill()
    for point in points {
        let radius = scale * 0.041
        NSBezierPath(ovalIn: NSRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)).fill()
    }
    canvas.unlockFocus()
    let bitmap = NSBitmapImageRep(data: canvas.tiffRepresentation!)!
    let data = bitmap.representation(using: .png, properties: [:])!
    let names: [String]
    switch size {
    case 16: names = ["icon_16x16.png"]
    case 32: names = ["icon_16x16@2x.png", "icon_32x32.png"]
    case 64: names = ["icon_32x32@2x.png"]
    case 128: names = ["icon_128x128.png"]
    case 256: names = ["icon_128x128@2x.png", "icon_256x256.png"]
    case 512: names = ["icon_256x256@2x.png", "icon_512x512.png"]
    default: names = ["icon_512x512@2x.png"]
    }
    for name in names { try data.write(to: URL(fileURLWithPath: output).appendingPathComponent(name)) }
}

if CommandLine.arguments.count > 2 {
    // An ICNS container of standard PNG representations, without recompression.
    func length(_ value: Int) -> Data {
        var value = UInt32(value).bigEndian
        return withUnsafeBytes(of: &value) { Data($0) }
    }
    var payload = Data()
    for (type, file) in [("icp4", "icon_16x16.png"), ("icp5", "icon_32x32.png"), ("icp6", "icon_32x32@2x.png"), ("ic07", "icon_128x128.png"), ("ic08", "icon_256x256.png"), ("ic09", "icon_512x512.png"), ("ic10", "icon_512x512@2x.png")] {
        let png = try Data(contentsOf: URL(fileURLWithPath: output).appendingPathComponent(file))
        payload.append(Data(type.utf8)); payload.append(length(png.count + 8)); payload.append(png)
    }
    var icns = Data("icns".utf8)
    icns.append(length(payload.count + 8)); icns.append(payload)
    try icns.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
}
