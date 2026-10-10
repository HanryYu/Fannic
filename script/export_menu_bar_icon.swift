import AppKit
import Foundation

@main
struct ExportMenuBarIcon {
    static func main() {
        do {
            let outputPath = CommandLine.arguments.dropFirst().first
                ?? "Resources/Branding/MenuBar"
            let outputDirectory = URL(fileURLWithPath: outputPath, isDirectory: true)
            try FileManager.default.createDirectory(
                at: outputDirectory,
                withIntermediateDirectories: true
            )

            for pixelSize in [18, 36, 360] {
                try exportPNG(pixelSize: pixelSize, to: outputDirectory)
            }
            try exportSVG(to: outputDirectory)
            try exportRotorLayerSVG(to: outputDirectory)
        } catch {
            fputs("Menu bar icon export failed: \(error)\n", stderr)
            exit(EXIT_FAILURE)
        }
    }

    private static func exportPNG(pixelSize: Int, to directory: URL) throws {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            throw ExportError.bitmapCreationFailed(pixelSize)
        }

        bitmap.size = NSSize(width: pixelSize, height: pixelSize)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.shouldAntialias = true
        context.imageInterpolation = .high
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize).fill()
        NSColor.black.setFill()
        MenuBarFanIcon.makePath(in: NSRect(
            x: 0,
            y: 0,
            width: pixelSize,
            height: pixelSize
        )).fill()
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw ExportError.pngEncodingFailed(pixelSize)
        }

        let filename = pixelSize == 360
            ? "Fannic-MenuBarIcon.png"
            : "Fannic-MenuBarIcon-\(pixelSize)px.png"
        try data.write(to: directory.appendingPathComponent(filename), options: .atomic)
    }

    private static func exportSVG(to directory: URL) throws {
        let path = MenuBarFanIcon.makePath(in: NSRect(x: 0, y: 0, width: 100, height: 100))
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="360" height="360">
          <path d="\(svgPathData(path, canvasSize: 100))" fill="#000000"/>
        </svg>
        """
        try Data(svg.utf8).write(
            to: directory.appendingPathComponent("Fannic-MenuBarIcon.svg"),
            options: .atomic
        )
    }

    private static func exportRotorLayerSVG(to directory: URL) throws {
        let canvasSize: CGFloat = 1024
        let path = MenuBarFanIcon.makePath(in: NSRect(x: 0, y: 0, width: 100, height: 100))
        let targetWidth = canvasSize * 0.52
        let scale = targetWidth / path.bounds.width
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
          <defs>
            <linearGradient id="fannic-ice-rotor" x1="18%" y1="4%" x2="82%" y2="96%">
              <stop offset="0%" stop-color="#F8FCFF"/>
              <stop offset="55%" stop-color="#DDF5FF"/>
              <stop offset="100%" stop-color="#A9E2F7"/>
            </linearGradient>
          </defs>
          <path d="\(svgPathData(path, canvasSize: 100))" transform="translate(512 512) scale(\(svgNumber(scale))) translate(-50 -50)" fill="url(#fannic-ice-rotor)"/>
        </svg>
        """
        try Data(svg.utf8).write(
            to: directory.appendingPathComponent("Fannic-Rotor-Layer.svg"),
            options: .atomic
        )
    }

    private static func svgPathData(_ path: NSBezierPath, canvasSize: CGFloat) -> String {
        var pathData = ""

        for index in 0..<path.elementCount {
            var points = Array(repeating: NSPoint.zero, count: 3)
            switch path.element(at: index, associatedPoints: &points) {
            case .moveTo:
                pathData += "M \(svgPoint(points[0], canvasSize: canvasSize)) "
            case .lineTo:
                pathData += "L \(svgPoint(points[0], canvasSize: canvasSize)) "
            case .curveTo, .cubicCurveTo:
                pathData += "C \(svgPoint(points[0], canvasSize: canvasSize)) \(svgPoint(points[1], canvasSize: canvasSize)) \(svgPoint(points[2], canvasSize: canvasSize)) "
            case .quadraticCurveTo:
                pathData += "Q \(svgPoint(points[0], canvasSize: canvasSize)) \(svgPoint(points[1], canvasSize: canvasSize)) "
            case .closePath:
                pathData += "Z "
            @unknown default:
                continue
            }
        }

        return pathData.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func svgPoint(_ point: NSPoint, canvasSize: CGFloat) -> String {
        let x = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(point.x))
        let y = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(canvasSize - point.y))
        return "\(x) \(y)"
    }

    private static func svgNumber(_ value: CGFloat) -> String {
        String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), Double(value))
    }
}

private enum ExportError: Error {
    case bitmapCreationFailed(Int)
    case pngEncodingFailed(Int)
}

extension ExportError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .bitmapCreationFailed(let size):
            "Could not create the \(size)×\(size) menu bar bitmap."
        case .pngEncodingFailed(let size):
            "Could not encode the \(size)×\(size) menu bar PNG."
        }
    }
}
