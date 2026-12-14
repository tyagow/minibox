import SwiftUI

/// Soft-edged silhouettes sit behind the glass. Drawn once at the size of the window.
struct MobileDusk: View {
    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                LinearGradient(stops: [
                    .init(color: Color(hex: 0x2E4772), location: 0),
                    .init(color: Color(hex: 0x485F8A), location: 0.29),
                    .init(color: Color(hex: 0x604C6A), location: 0.47),
                    .init(color: Color(hex: 0x935765), location: 0.56),
                    .init(color: Color(hex: 0x354F73), location: 0.7)
                ], startPoint: .top, endPoint: .bottom)
                EllipticalGradient(colors: [Color(hex: 0x344B6C), .clear], center: .init(x: 0, y: 0.41),
                                   startRadiusFraction: 0, endRadiusFraction: 0.61)
                EllipticalGradient(colors: [Color(hex: 0xC983A1, opacity: 0.24), .clear],
                                   center: .init(x: 1, y: 0.28), endRadiusFraction: 0.42)
                Ellipse().fill(Color(hex: 0xE892A8, opacity: 0.15))
                    .frame(width: size.width * 0.81, height: size.height * 0.045)
                    .rotationEffect(.degrees(-22)).blur(radius: 16)
                    .offset(x: size.width * 0.28, y: -size.height * 0.25)
                ridge(size, [0.59, 0.565, 0.54, 0.552, 0.57, 0.536, 0.512, 0.535, 0.565, 0.56, 0.523], 0x48638F)
                ridge(size, [0.65, 0.61, 0.58, 0.591, 0.605, 0.595, 0.58, 0.585, 0.61, 0.59, 0.552], 0x38517C)
                ridge(size, [0.67, 0.64, 0.66, 0.68, 0.70, 0.72, 0.70, 0.67, 0.665, 0.62, 0.60], 0x294366)
                ridge(size, [0.77, 0.75, 0.735, 0.69, 0.68, 0.7, 0.735, 0.765, 0.77, 0.765, 0.79], 0x213958)
                EllipticalGradient(colors: [Color(hex: 0x995E8C, opacity: 0.5), .clear],
                                   center: .init(x: 0.79, y: 1.05), endRadiusFraction: 0.32)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func ridge(_ size: CGSize, _ heights: [CGFloat], _ color: UInt32) -> some View {
        Path { path in
            path.move(to: CGPoint(x: -16, y: size.height + 16))
            for (index, value) in heights.enumerated() {
                let x = (size.width + 32) * CGFloat(index) / CGFloat(heights.count - 1) - 16
                path.addLine(to: CGPoint(x: x, y: size.height * value))
            }
            path.addLine(to: CGPoint(x: size.width + 16, y: size.height + 16))
            path.closeSubpath()
        }
        .fill(LinearGradient(colors: [Color(hex: color), Color(hex: 0x142C48)], startPoint: .top, endPoint: .bottom))
        .blur(radius: 5)
    }
}

enum Dusk {
    static let secondary = Color(hex: 0xEEF3FF)
    static let muted = Color(hex: 0xDFE9FA)
    static let amber = Color(hex: 0xFFA532)
    static let gold = Color(hex: 0xFFE3A9)
    static let mint = Color(hex: 0xBFFFEA)
    static let navy = Color(hex: 0x0F1D36)
    static let pearl = LinearGradient(colors: [Color(hex: 0xF4F6FF), Color(hex: 0xB6C3DF), Color(hex: 0xE5E8F4)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
}

private struct DuskGlass: ViewModifier {
    @Environment(\.displayScale) private var scale
    let radius: CGFloat
    let tint: Color
    let urgent: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content.background {
            ZStack(alignment: .leading) {
                shape.fill(.ultraThinMaterial).opacity(0.19)
                shape.fill(tint)
                shape.fill(LinearGradient(colors: [Color(hex: 0xC5DEFF, opacity: 0.12), .white.opacity(0.025), Color(hex: 0xD0D9FF, opacity: 0.09)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                if urgent {
                    LinearGradient(stops: [.init(color: Dusk.amber, location: 0),
                                           .init(color: Dusk.amber, location: radius > 20 ? 0.23 : 0.98),
                                           .init(color: .clear, location: radius > 20 ? 0.3 : 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(width: 5)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.49), lineWidth: 1 / scale))
            .shadow(color: Dusk.navy.opacity(0.18), radius: 9, y: 5)
        }
    }
}

extension View {
    func duskGlass(radius: CGFloat = 20, tint: Color = Color(hex: 0x1D3865, opacity: 0.5), urgent: Bool = false) -> some View {
        modifier(DuskGlass(radius: radius, tint: tint, urgent: urgent))
    }
}

struct DuskButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var primary = false
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var scale

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(compact ? .caption.weight(.semibold) : .headline)
            .foregroundStyle(enabled ? (primary ? Dusk.navy : .white) : Dusk.muted)
            .multilineTextAlignment(.center)
            .padding(.horizontal, compact ? 5 : 12)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: compact ? 32 : 46)
            .background {
                if enabled && primary {
                    Capsule().fill(Dusk.pearl)
                } else {
                    Capsule().fill(.ultraThinMaterial).opacity(0.32)
                    Capsule().fill(Dusk.navy.opacity(enabled ? 0.46 : 0.68))
                    Capsule().fill(LinearGradient(colors: [.white.opacity(0.19), .white.opacity(0.065)],
                                                   startPoint: .top, endPoint: .bottom))
                }
            }
            .overlay(Capsule().strokeBorder(.white.opacity(enabled ? 0.65 : 0.16), lineWidth: 1 / scale))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct DuskLine: View {
    @Environment(\.displayScale) private var scale
    var body: some View {
        Rectangle().fill(.white.opacity(0.45)).frame(height: 1 / scale)
    }
}
