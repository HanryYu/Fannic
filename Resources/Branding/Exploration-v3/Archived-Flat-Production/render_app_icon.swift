import AppKit
import CoreGraphics
import Foundation

@main
struct RenderAppIcon {
    private static let canvasSize: CGFloat = 1024
    private static let panelSize: CGFloat = 824
    private static let rotorWidth: CGFloat = 570

    static func main() {
        do {
            let outputPath = CommandLine.arguments.dropFirst().first ?? "Resources/Branding"
            let outputDirectory = URL(fileURLWithPath: outputPath, isDirectory: true)
            try FileManager.default.createDirectory(
                at: outputDirectory,
                withIntermediateDirectories: true
            )

            for appearance in Appearance.allCases {
                try renderPNG(appearance, to: outputDirectory)
            }
            try writeAppIconSVG(to: outputDirectory)
            try writeTransparentRotorSVG(
                to: URL(fileURLWithPath: "Resources/AppIcon.icon/Assets", isDirectory: true)
            )
            try writeTransparentRotorSVG(
                to: URL(fileURLWithPath: "Resources/Branding/MenuBar", isDirectory: true)
            )
        } catch {
            fputs("App icon rendering failed: \(error.localizedDescription)\n", stderr)
            exit(EXIT_FAILURE)
        }
    }

    private static func renderPNG(_ appearance: Appearance, to directory: URL) throws {
        let pixelSize = Int(canvasSize)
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
            throw RenderError.bitmapCreationFailed
        }

        bitmap.size = NSSize(width: pixelSize, height: pixelSize)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.shouldAntialias = true
        context.imageInterpolation = .high
        let cg = context.cgContext
        cg.setAllowsAntialiasing(true)
        cg.setShouldAntialias(true)
        cg.clear(CGRect(x: 0, y: 0, width: canvasSize, height: canvasSize))

        drawBackplate(appearance.palette, in: cg)
        drawRotor(appearance.palette, in: cg)

        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw RenderError.pngEncodingFailed
        }
        try data.write(
            to: directory.appendingPathComponent(appearance.filename),
            options: .atomic
        )
    }

    private static func drawBackplate(_ palette: Palette, in context: CGContext) {
        let rect = NSRect(
            x: (canvasSize - panelSize) / 2,
            y: (canvasSize - panelSize) / 2,
            width: panelSize,
            height: panelSize
        )
        let radius: CGFloat = 184
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -7),
            blur: 22,
            color: palette.panelShadow.cgColor
        )
        palette.panelShadowSeed.setFill()
        path.fill()
        context.restoreGState()

        fillGradient(
            path,
            colors: palette.panelGradient,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            in: context
        )

        context.saveGState()
        path.lineWidth = 1.5
        palette.panelEdge.setStroke()
        path.stroke()
        context.restoreGState()
    }

    private static func drawRotor(_ palette: Palette, in context: CGContext) {
        let path = makeRotorPath()
        let underEdge = translated(path, x: 0, y: -3)
        let edgeBounds = underEdge.bounds
        let rotorBounds = path.bounds

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -4), blur: 8,
                          color: NSColor(srgbRed: 0.03, green: 0.16, blue: 0.38, alpha: 0.16).cgColor)
        NSColor.white.setFill()
        path.fill()
        context.restoreGState()

        fillGradient(
            underEdge,
            colors: palette.rotorEdgeGradient,
            start: CGPoint(x: edgeBounds.midX, y: edgeBounds.maxY),
            end: CGPoint(x: edgeBounds.midX, y: edgeBounds.minY),
            in: context
        )
        fillGradient(
            path,
            colors: palette.rotorFaceGradient,
            start: CGPoint(x: rotorBounds.midX, y: rotorBounds.maxY),
            end: CGPoint(x: rotorBounds.midX, y: rotorBounds.minY),
            in: context
        )

        drawHub(palette, in: context)
    }

    private static func drawHub(_ palette: Palette, in context: CGContext) {
        let geometryScale = rotorFrameSize / 100
        let radius = 7.5 * geometryScale
        let center = CGPoint(x: canvasSize / 2, y: canvasSize / 2)
        let hub = NSBezierPath(ovalIn: NSRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        ))
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -2),
            blur: 4,
            color: palette.hubShadow.cgColor
        )
        palette.hubShadowSeed.setFill()
        hub.fill()
        context.restoreGState()

        fillGradient(
            hub,
            colors: palette.hubGradient,
            start: CGPoint(x: center.x, y: center.y + radius),
            end: CGPoint(x: center.x, y: center.y - radius),
            in: context
        )

        context.saveGState()
        hub.lineWidth = 1.2
        palette.hubEdge.setStroke()
        hub.stroke()
        context.restoreGState()
    }

    private static func fillGradient(
        _ path: NSBezierPath,
        colors: [NSColor],
        start: CGPoint,
        end: CGPoint,
        in context: CGContext
    ) {
        context.saveGState()
        path.addClip()
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: colors.map(\.cgColor) as CFArray,
            locations: nil
        ) else {
            context.restoreGState()
            return
        }
        context.drawLinearGradient(gradient, start: start, end: end, options: [])
        context.restoreGState()
    }

    private static func makeRotorPath() -> NSBezierPath {
        let frameSize = rotorFrameSize
        let frame = NSRect(
            x: (canvasSize - frameSize) / 2,
            y: (canvasSize - frameSize) / 2,
            width: frameSize,
            height: frameSize
        )
        return MenuBarFanIcon.makePath(in: frame)
    }

    private static var rotorFrameSize: CGFloat {
        let unitPath = MenuBarFanIcon.makePath(in: NSRect(x: 0, y: 0, width: 100, height: 100))
        return rotorWidth * 100 / unitPath.bounds.width
    }

    private static func translated(_ path: NSBezierPath, x: CGFloat, y: CGFloat) -> NSBezierPath {
        let copy = path.copy() as! NSBezierPath
        var transform = AffineTransform()
        transform.translate(x: x, y: y)
        copy.transform(using: transform)
        return copy
    }

    private static func writeAppIconSVG(to directory: URL) throws {
        let tile = backplatePath()
        let rotor = makeRotorPath()
        let hubRadius = 7.5 * rotorFrameSize / 100
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
          <defs>
            <linearGradient id="panel" x1="0%" y1="0%" x2="100%" y2="100%">
              <stop offset="0%" stop-color="#24ADF4"/>
              <stop offset="100%" stop-color="#0755E9"/>
            </linearGradient>
            <linearGradient id="rotor-edge" x1="50%" y1="0%" x2="50%" y2="100%">
              <stop offset="0%" stop-color="#A9E3FB"/>
              <stop offset="100%" stop-color="#77BFEA"/>
            </linearGradient>
            <linearGradient id="rotor-face" x1="50%" y1="0%" x2="50%" y2="100%">
              <stop offset="0%" stop-color="#FFFFFF"/>
              <stop offset="55%" stop-color="#F8FCFF"/>
              <stop offset="100%" stop-color="#E5F4FC"/>
            </linearGradient>
            <linearGradient id="hub-face" x1="50%" y1="0%" x2="50%" y2="100%">
              <stop offset="0%" stop-color="#FFFFFF"/>
              <stop offset="100%" stop-color="#EAF6FD"/>
            </linearGradient>
            <filter id="tile-shadow" x="-8%" y="-8%" width="116%" height="120%">
              <feDropShadow dx="0" dy="7" stdDeviation="12" flood-color="#08234B" flood-opacity="0.20"/>
            </filter>
            <filter id="rotor-shadow" x="-10%" y="-10%" width="120%" height="125%">
              <feDropShadow dx="0" dy="2" stdDeviation="3" flood-color="#07366F" flood-opacity="0.08"/>
            </filter>
            <filter id="hub-shadow" x="-20%" y="-20%" width="140%" height="150%">
              <feDropShadow dx="0" dy="1" stdDeviation="2" flood-color="#174F80" flood-opacity="0.10"/>
            </filter>
          </defs>
          <path d="\(svgPathData(tile))" fill="#0D5DE3" filter="url(#tile-shadow)"/>
          <path d="\(svgPathData(tile))" fill="url(#panel)" stroke="#BCEAFF" stroke-opacity="0.18" stroke-width="1.5"/>
          <path d="\(svgPathData(translated(rotor, x: 0, y: -3)))" fill="url(#rotor-edge)"/>
          <path d="\(svgPathData(rotor))" fill="url(#rotor-face)" filter="url(#rotor-shadow)"/>
          <circle cx="512" cy="512" r="\(svgNumber(hubRadius))" fill="url(#hub-face)" stroke="#D8EDF8" stroke-width="1.2" filter="url(#hub-shadow)"/>
        </svg>
        """
        try Data(svg.utf8).write(
            to: directory.appendingPathComponent("AppIcon-Source.svg"),
            options: .atomic
        )
    }

    private static func writeTransparentRotorSVG(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let rotor = makeRotorPath()
        let hubRadius = 7.5 * rotorFrameSize / 100
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
          <defs>
            <linearGradient id="rotor-edge" x1="50%" y1="0%" x2="50%" y2="100%">
              <stop offset="0%" stop-color="#A9E3FB"/>
              <stop offset="100%" stop-color="#77BFEA"/>
            </linearGradient>
            <linearGradient id="rotor-face" x1="50%" y1="0%" x2="50%" y2="100%">
              <stop offset="0%" stop-color="#FFFFFF"/>
              <stop offset="55%" stop-color="#F8FCFF"/>
              <stop offset="100%" stop-color="#E5F4FC"/>
            </linearGradient>
            <linearGradient id="hub-face" x1="50%" y1="0%" x2="50%" y2="100%">
              <stop offset="0%" stop-color="#FFFFFF"/>
              <stop offset="100%" stop-color="#EAF6FD"/>
            </linearGradient>
            <filter id="rotor-shadow" x="-10%" y="-10%" width="120%" height="125%">
              <feDropShadow dx="0" dy="2" stdDeviation="3" flood-color="#07366F" flood-opacity="0.08"/>
            </filter>
            <filter id="hub-shadow" x="-20%" y="-20%" width="140%" height="150%">
              <feDropShadow dx="0" dy="1" stdDeviation="2" flood-color="#174F80" flood-opacity="0.10"/>
            </filter>
          </defs>
          <path d="\(svgPathData(translated(rotor, x: 0, y: -3)))" fill="url(#rotor-edge)"/>
          <path d="\(svgPathData(rotor))" fill="url(#rotor-face)" filter="url(#rotor-shadow)"/>
          <circle cx="512" cy="512" r="\(svgNumber(hubRadius))" fill="url(#hub-face)" stroke="#D8EDF8" stroke-width="1.2" filter="url(#hub-shadow)"/>
        </svg>
        """
        try Data(svg.utf8).write(
            to: directory.appendingPathComponent("Fannic-Rotor-Layer.svg"),
            options: .atomic
        )
    }

    private static func backplatePath() -> NSBezierPath {
        let rect = NSRect(
            x: (canvasSize - panelSize) / 2,
            y: (canvasSize - panelSize) / 2,
            width: panelSize,
            height: panelSize
        )
        return NSBezierPath(roundedRect: rect, xRadius: 184, yRadius: 184)
    }

    private static func svgPathData(_ path: NSBezierPath) -> String {
        var output = ""
        for index in 0..<path.elementCount {
            var points = Array(repeating: NSPoint.zero, count: 3)
            switch path.element(at: index, associatedPoints: &points) {
            case .moveTo:
                output += "M \(svgPoint(points[0])) "
            case .lineTo:
                output += "L \(svgPoint(points[0])) "
            case .curveTo, .cubicCurveTo:
                output += "C \(svgPoint(points[0])) \(svgPoint(points[1])) \(svgPoint(points[2])) "
            case .quadraticCurveTo:
                output += "Q \(svgPoint(points[0])) \(svgPoint(points[1])) "
            case .closePath:
                output += "Z "
            @unknown default:
                continue
            }
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func svgPoint(_ point: NSPoint) -> String {
        "\(svgNumber(point.x)) \(svgNumber(canvasSize - point.y))"
    }

    private static func svgNumber(_ value: CGFloat) -> String {
        String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(value))
    }
}

private enum Appearance: CaseIterable {
    case `default`
    case dark
    case lightSource

    var filename: String {
        switch self {
        case .default: "AppIcon-Default.png"
        case .dark: "AppIcon-Dark.png"
        case .lightSource: "AppIcon-Light-Source.png"
        }
    }

    var palette: Palette {
        switch self {
        case .default:
            Palette(
                panelGradient: [Color.hex(0x24ADF4), Color.hex(0x0755E9)],
                panelShadowSeed: Color.hex(0x0D5DE3),
                panelShadow: Color.hex(0x08234B, alpha: 0.18),
                panelEdge: Color.hex(0xD5F2FF, alpha: 0.23),
                rotorEdgeGradient: [Color.hex(0xB4E8FB), Color.hex(0x79C1EA)],
                rotorFaceGradient: [Color.hex(0xFFFFFF), Color.hex(0xF8FCFF), Color.hex(0xE5F4FC)],
                hubGradient: [Color.hex(0xFFFFFF), Color.hex(0xEAF6FD)],
                hubShadowSeed: Color.hex(0xFFFFFF),
                hubShadow: Color.hex(0x174F80, alpha: 0.10),
                hubEdge: Color.hex(0xD8EDF8, alpha: 0.9)
            )
        case .dark:
            Palette(
                panelGradient: [Color.hex(0x12477E), Color.hex(0x071B43)],
                panelShadowSeed: Color.hex(0x09295B),
                panelShadow: Color.hex(0x020817, alpha: 0.32),
                panelEdge: Color.hex(0x6AA9E0, alpha: 0.22),
                rotorEdgeGradient: [Color.hex(0xA4DFF8), Color.hex(0x69B2E0)],
                rotorFaceGradient: [Color.hex(0xFFFFFF), Color.hex(0xF7FCFF), Color.hex(0xE1F2FC)],
                hubGradient: [Color.hex(0xFFFFFF), Color.hex(0xE6F4FD)],
                hubShadowSeed: Color.hex(0xFFFFFF),
                hubShadow: Color.hex(0x06172D, alpha: 0.20),
                hubEdge: Color.hex(0xC5E7F6, alpha: 0.9)
            )
        case .lightSource:
            Palette(
                panelGradient: [Color.hex(0xA8DFF8), Color.hex(0x5A9FE0)],
                panelShadowSeed: Color.hex(0x6AA9DC),
                panelShadow: Color.hex(0x234B70, alpha: 0.16),
                panelEdge: Color.hex(0xF2FCFF, alpha: 0.56),
                rotorEdgeGradient: [Color.hex(0xD2F1FC), Color.hex(0x87C7EC)],
                rotorFaceGradient: [Color.hex(0xFFFFFF), Color.hex(0xFCFEFF), Color.hex(0xEDF8FD)],
                hubGradient: [Color.hex(0xFFFFFF), Color.hex(0xF0F9FE)],
                hubShadowSeed: Color.hex(0xFFFFFF),
                hubShadow: Color.hex(0x235478, alpha: 0.12),
                hubEdge: Color.hex(0xE1F2FA, alpha: 0.9)
            )
        }
    }
}

private struct Palette {
    let panelGradient: [NSColor]
    let panelShadowSeed: NSColor
    let panelShadow: NSColor
    let panelEdge: NSColor
    let rotorEdgeGradient: [NSColor]
    let rotorFaceGradient: [NSColor]
    let hubGradient: [NSColor]
    let hubShadowSeed: NSColor
    let hubShadow: NSColor
    let hubEdge: NSColor
}

private enum Color {
    static func hex(_ rgb: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
            green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255,
            alpha: alpha
        )
    }
}

private enum RenderError: LocalizedError {
    case bitmapCreationFailed
    case pngEncodingFailed

    var errorDescription: String? {
        switch self {
        case .bitmapCreationFailed: "Could not create the app icon bitmap."
        case .pngEncodingFailed: "Could not encode the app icon PNG."
        }
    }
}
