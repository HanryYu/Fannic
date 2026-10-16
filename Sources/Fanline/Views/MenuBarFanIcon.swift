import AppKit

/// A full, framed exhaust-fan silhouette for the macOS menu bar.
///
/// The image is intentionally a template so macOS can tint it for the current
/// menu bar appearance and selected state.
enum MenuBarFanIcon {
    @MainActor static let image: NSImage = {
        // Materialized 1x/2x representations survive SwiftUI's status-item image
        // conversion without depending on an AppKit deferred drawing callback.
        let bundled = NSImage(size: NSSize(width: 18, height: 18))
        for name in ["FannicMenuBarTemplate", "FannicMenuBarTemplate@2x"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "png"),
               let data = try? Data(contentsOf: url),
               let representation = NSBitmapImageRep(data: data) {
                representation.size = NSSize(width: 18, height: 18)
                bundled.addRepresentation(representation)
            }
        }
        if !bundled.representations.isEmpty {
            bundled.isTemplate = true
            bundled.accessibilityDescription = "Fannic"
            return bundled
        }

        // Vector fallback for previews and the standalone asset exporters.
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            NSColor.black.setFill()
            makePath(in: rect).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()

    /// Builds a rounded housing and four broad swept blades for the status item.
    static func makePath(in rect: NSRect) -> NSBezierPath {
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
            let angle = Double(blade) * 2 * .pi / 4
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
