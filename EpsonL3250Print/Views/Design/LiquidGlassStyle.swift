import SwiftUI

enum GlassIntensity {
    case subtle
    case regular
    case prominent
}

struct LiquidGlassBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [Color(red: 0.04, green: 0.06, blue: 0.11), Color(red: 0.07, green: 0.10, blue: 0.18)]
                    : [Color(red: 0.93, green: 0.96, blue: 0.99), Color(red: 0.88, green: 0.92, blue: 0.97)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14))
                .frame(width: 340, height: 340)
                .blur(radius: 90)
                .offset(x: -110, y: -230)

            Circle()
                .fill(Color.cyan.opacity(colorScheme == .dark ? 0.16 : 0.13))
                .frame(width: 280, height: 280)
                .blur(radius: 85)
                .offset(x: 130, y: 240)
        }
    }
}

struct LiquidGlassSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    let intensity: GlassIntensity
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let material: Material = switch intensity {
        case .subtle: .ultraThinMaterial
        case .regular: .thinMaterial
        case .prominent: .regularMaterial
        }

        let topRimOpacity: Double = colorScheme == .dark ? 0.34 : 0.85
        let bottomRimOpacity: Double = colorScheme == .dark ? 0.08 : 0.25

        if #available(iOS 26.0, *) {
            content
                .background(material, in: shape)
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(topRimOpacity),
                                Color.white.opacity(bottomRimOpacity)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.09),
                    radius: intensity == .prominent ? 20 : 12,
                    x: 0,
                    y: intensity == .prominent ? 10 : 6
                )
        } else {
            content
                .background(material, in: shape)
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(topRimOpacity),
                                Color.white.opacity(bottomRimOpacity)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.08),
                    radius: intensity == .prominent ? 18 : 10,
                    x: 0,
                    y: intensity == .prominent ? 8 : 5
                )
        }
    }
}

extension View {
    func liquidGlassSurface(
        cornerRadius: CGFloat = 24,
        intensity: GlassIntensity = .regular
    ) -> some View {
        modifier(LiquidGlassSurfaceModifier(cornerRadius: cornerRadius, intensity: intensity))
    }
}
