import AppKit

// Package selected artwork at Finder's exact dimensions. Real draggable icons
// are positioned by configure_dmg_layout.py, never baked into the background.
let output = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/DMG")
let source = "Resources/Branding/DMG-Background-Source.png"
guard let image = NSImage(contentsOfFile: source),
      let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("Cannot load DMG artwork: \(source)")
}
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
func representation(scale: Int) -> NSBitmapImageRep {
    let context = CGContext(data: nil, width: 700 * scale, height: 460 * scale,
        bitsPerComponent: 8, bytesPerRow: 700 * scale * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 700 * scale, height: 460 * scale))
    let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
    bitmap.size = NSSize(width: 700, height: 460)
    return bitmap
}
let one = representation(scale: 1), two = representation(scale: 2)
try two.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("background.png"))
let retina = NSImage(size: NSSize(width: 700, height: 460))
retina.addRepresentation(one)
retina.addRepresentation(two)
try retina.tiffRepresentation!.write(to: output.appendingPathComponent("background.tiff"))
print("Packaged 700 × 460 pt background, 1x/2x TIFF and 1400 × 920 PNG.")
