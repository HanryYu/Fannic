import SwiftUI

/// A restrained material backdrop; clipped to the preview pane's exact bounds.
struct FanlinePreviewSurface: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    private static let texture: NSImage? = Bundle.main.url(forResource: "PreviewBackdrop", withExtension: "png").flatMap(NSImage.init(contentsOf:))

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Rectangle().fill(.regularMaterial)
                if !reduceTransparency, let texture = Self.texture {
                    Image(nsImage: texture)
                        .resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .opacity(colorScheme == .dark ? 0.065 : 0.38)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
