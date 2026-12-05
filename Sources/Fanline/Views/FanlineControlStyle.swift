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
        @Environment(\.fanlineAtmosphere) private var atmosphere
        @State private var hovered = false

        var body: some View {
            let accented = prominent && isEnabled
            let dark = colorScheme == .dark
            let shape = RoundedRectangle(cornerRadius: atmosphere ? 8 : 6, style: .continuous)
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ink(accented: accented))
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .background {
                    shape.fill(surface(accented: accented, dark: dark))
                        .overlay {
                            shape.fill(configuration.isPressed && isEnabled
                                       ? Color.black.opacity(dark ? 0.20 : 0.08)
                                       : (hovered && isEnabled ? Color.primary.opacity(atmosphere ? 0.07 : 0.045) : Color.clear))
                        }
                }
                .overlay {
                    shape.strokeBorder(edge(accented: accented, dark: dark), lineWidth: 1 / displayScale)
                }
                .contentShape(shape)
                .scaleEffect(configuration.isPressed && isEnabled ? 0.97 : 1)
                .onHover { hovered = $0 }
                .motion(FanlineMotion.feedback, value: hovered)
                .motion(FanlineMotion.feedback, value: configuration.isPressed)
        }

        /// On the atmosphere the accent would sink into the backdrop, so white carries emphasis.
        private func ink(accented: Bool) -> Color {
            if atmosphere { return accented ? Color.black.opacity(0.82) : Color.white.opacity(isEnabled ? 0.94 : 0.4) }
            return accented ? Color.white : Color.primary.opacity(isEnabled ? 0.88 : 0.35)
        }

        private func surface(accented: Bool, dark: Bool) -> Color {
            if atmosphere { return Color.white.opacity(accented ? 0.94 : 0.13) }
            return accented ? Color.accentColor : Color(nsColor: dark ? .controlColor : .controlBackgroundColor).opacity(dark ? 0.4 : 1)
        }

        private func edge(accented: Bool, dark: Bool) -> Color {
            if atmosphere { return Color.white.opacity(accented ? 0 : 0.12) }
            return accented ? Color.black.opacity(0.08) : (dark ? Color.white.opacity(0.12) : Color.black.opacity(0.16))
        }
    }
}
