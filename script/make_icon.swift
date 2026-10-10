import AppKit

// Package approved artwork without redrawing or distorting the source.
let args = CommandLine.arguments
 guard args.count >= 3 else { fatalError("Usage: make_icon.swift output.iconset output.icns [source.png]") }
let source = args.count > 3 ? args[3] : "Resources/Branding/AppIcon-Default.png"
guard let image = NSImage(contentsOfFile: source),
      let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("Cannot load icon artwork: \(source)")
}
let directory = URL(fileURLWithPath: args[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
let entries: [(Int, String, String)] = [
    (16, "icon_16x16.png", "icp4"), (32, "icon_16x16@2x.png", "ic11"),
    (32, "icon_32x32.png", "icp5"), (64, "icon_32x32@2x.png", "ic12"),
    (128, "icon_128x128.png", "ic07"), (256, "icon_128x128@2x.png", "ic13"),
    (256, "icon_256x256.png", "ic08"), (512, "icon_256x256@2x.png", "ic14"),
    (512, "icon_512x512.png", "ic09"), (1024, "icon_512x512@2x.png", "ic10")
]
func length(_ value: Int) -> Data {
    var bigEndian = UInt32(value).bigEndian
    return withUnsafeBytes(of: &bigEndian) { Data($0) }
}
var payload = Data()
for (size, name, type) in entries {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
        bytesPerRow: size * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: size, height: size))
    let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
    let png = bitmap.representation(using: .png, properties: [:])!
    try png.write(to: directory.appendingPathComponent(name))
    payload.append(Data(type.utf8)); payload.append(length(png.count + 8)); payload.append(png)
}
var icns = Data("icns".utf8)
icns.append(length(payload.count + 8)); icns.append(payload)
try icns.write(to: URL(fileURLWithPath: args[2]))
print("Packaged \(entries.count) representations: \(args[2])")
