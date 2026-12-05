import AppKit

/// A full, framed exhaust-fan silhouette for the macOS menu bar.
///
/// The image is intentionally a template so macOS can tint it for the current
/// menu bar appearance and selected state.
enum MenuBarFanIcon {
    /// The four blades repeat every quarter turn, so this many frames cover every rotor position.
    static let rotorSteps = 30
    private static let iconSide: CGFloat = 18
    private static let badgeSide: CGFloat = 9.5

    private struct Frame: Hashable {
        let step: Int
        let badge: String?
    }

    @MainActor private static var frames: [Frame: NSImage] = [:]

    /// The status item image for one rotor position, with the running choice as a corner badge.
    @MainActor static func image(step: Int = 0, badge: String? = nil) -> NSImage {
        let frame = Frame(step: ((step % rotorSteps) + rotorSteps) % rotorSteps, badge: badge)
        if let cached = frames[frame] { return cached }
        let image = render(frame)
        frames[frame] = image
        return image
    }

    /// Materialized 1x/2x representations survive SwiftUI's status-item image
    /// conversion without depending on an AppKit deferred drawing callback.
    private static func render(_ frame: Frame) -> NSImage {
        // The badge hangs past the housing's corner instead of covering a blade.
        let size = NSSize(width: frame.badge == nil ? iconSide : iconSide + 5, height: iconSide)
        let image = NSImage(size: size)
        for scale in [1, 2] as [CGFloat] {
            guard let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { continue }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.cgContext.scaleBy(x: scale, y: scale)
            NSColor.black.setFill()
            makePath(in: NSRect(x: 0, y: 0, width: iconSide, height: iconSide),
                     rotation: -CGFloat(frame.step) / CGFloat(rotorSteps) * .pi / 2).fill()
            if let badge = frame.badge { drawBadge(badge, canvas: size, in: context.cgContext) }
            context.flushGraphics()
            NSGraphicsContext.restoreGraphicsState()
            bitmap.size = size
            image.addRepresentation(bitmap)
        }
        image.isTemplate = true
        image.accessibilityDescription = "Fannic"
        return image
    }

    /// A solid tile with the glyph cut out of it stays legible at any menu bar tint.
    private static func drawBadge(_ glyph: String, canvas: NSSize, in context: CGContext) {
        let tile = CGRect(x: canvas.width - badgeSide, y: 0, width: badgeSide, height: badgeSide)
        context.setBlendMode(.destinationOut)
        context.addPath(CGPath(roundedRect: tile.insetBy(dx: -1.25, dy: -1.25), cornerWidth: 3.8, cornerHeight: 3.8, transform: nil))
        context.fillPath()
        context.setBlendMode(.normal)
        context.addPath(CGPath(roundedRect: tile, cornerWidth: 2.6, cornerHeight: 2.6, transform: nil))
        context.fillPath()

        let base = NSFont.systemFont(ofSize: 8, weight: .heavy)
        let font = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 8) } ?? base
        let text = NSAttributedString(string: glyph, attributes: [.font: font, .foregroundColor: NSColor.black])
        let width = text.size().width
        context.setBlendMode(.destinationOut)
        text.draw(at: NSPoint(x: tile.midX - width / 2, y: tile.midY - font.capHeight / 2 + font.descender))
        context.setBlendMode(.normal)
    }

    /// Builds a rounded housing and four broad swept blades for the status item.
    /// `rotation` turns the blades and hub inside the fixed housing. The blades
    /// lean counter-clockwise, so a turning fan runs the other way: negative angles.
    static func makePath(in rect: NSRect, rotation: CGFloat = 0) -> NSBezierPath {
        let path = NSBezierPath()
        path.windingRule = .nonZero
        let scale = min(rect.width, rect.height) / 100
        let center = NSPoint(x: rect.midX, y: rect.midY)

        // A 1.26-point housing reads as an exhaust unit at the native 18-point size.
        // Reverse the inner contour so the opening stays transparent under nonzero fill.
        func housingRect(_ inset: CGFloat) -> NSRect {
            NSRect(x: center.x + (inset - 50) * scale,
                   y: center.y + (inset - 50) * scale,
                   width: (100 - inset * 2) * scale,
                   height: (100 - inset * 2) * scale)
        }
        path.append(NSBezierPath(roundedRect: housingRect(5),
                                 xRadius: 20 * scale, yRadius: 20 * scale))
        path.append(NSBezierPath(roundedRect: housingRect(12),
                                 xRadius: 13 * scale, yRadius: 13 * scale).reversed)

        for blade in 0..<4 {
            let angle = Double(blade) * 2 * .pi / 4 + Double(rotation)
            let cosine = cos(angle)
            let sine = sin(angle)

            func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                NSPoint(
                    x: center.x + (x * cosine - y * sine) * scale,
                    y: center.y + (x * sine + y * cosine) * scale
                )
            }

            // Broad curved paddles fill the housing while leaving clear air gaps.
            // The sweep suggests rotation without relying on hairline details.
            path.move(to: point(-4, 7))
            path.curve(to: point(-20, 24),
                       controlPoint1: point(-10, 15),
                       controlPoint2: point(-27, 15))
            path.curve(to: point(-11, 32),
                       controlPoint1: point(-18, 30),
                       controlPoint2: point(-16, 32))
            path.curve(to: point(8, 28),
                       controlPoint1: point(-3, 33),
                       controlPoint2: point(6, 33))
            path.curve(to: point(5, 7),
                       controlPoint1: point(12, 22),
                       controlPoint2: point(10, 15))
            path.close()
        }

        let hubRadius = 8.5 * scale
        path.append(NSBezierPath(ovalIn: NSRect(
            x: center.x - hubRadius,
            y: center.y - hubRadius,
            width: hubRadius * 2,
            height: hubRadius * 2
        )).reversed)
        return path
    }
}
