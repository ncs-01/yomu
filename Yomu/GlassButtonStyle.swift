import SwiftUI

/// Floating glass control whose whole shape is tappable. Sizing has to happen inside the style:
/// a frame applied outside a Button enlarges the look but not the touch area.
struct GlassButtonStyle: ButtonStyle {
    /// Fixed width for circular buttons; nil hugs the label.
    var width: CGFloat?
    var height: CGFloat = 44
    /// Dark glass, so white icons stay visible with a white page behind them.
    var isDark = false
    /// Solid yellow, for a mode that is switched on.
    var isOn = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, width == nil ? 14 : 0)
            .frame(width: width, height: height)
            .contentShape(.capsule)
            .glassEffect(.regular.tint(isOn ? .yellow : isDark ? .black.opacity(0.55) : nil).interactive(), in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
