import SwiftUI

/// A quiet control surface shared by the editor, settings and sheets.
struct FanlineControlStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        Surface(configuration: configuration, prominent: prominent)
    }

    private struct Surface: View {
        let configuration: ButtonStyle.Configuration
        let prominent: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.displayScale) private var displayScale
        @State private var hovered = false

        var body: some View {
            let accented = prominent && isEnabled
            let dark = colorScheme == .dark
            let surface = Color(nsColor: dark ? .controlColor : .controlBackgroundColor).opacity(dark ? 0.4 : 1)
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(accented ? Color.white : Color.primary.opacity(isEnabled ? 0.88 : 0.35))
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .background {
                    shape.fill(accented ? Color.accentColor : surface)
                        .overlay {
                            shape.fill(configuration.isPressed && isEnabled
                                       ? Color.black.opacity(dark ? 0.20 : 0.08)
                                       : (hovered && isEnabled ? Color.primary.opacity(0.045) : Color.clear))
                        }
                }
                .overlay {
                    shape.strokeBorder(accented ? Color.black.opacity(0.08)
                                       : (dark ? Color.white.opacity(0.12) : Color.black.opacity(0.16)),
                                       lineWidth: 1 / displayScale)
                }
                .contentShape(shape)
                .onHover { hovered = $0 }
        }
    }
}
