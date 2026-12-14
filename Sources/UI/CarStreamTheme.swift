import SwiftUI

enum CarStreamTheme {
    static let night = Color(rgb: 0x050B18)
    static let panel = Color(rgb: 0x0B1E38)
    static let blue = Color(rgb: 0x168BFF)
    static let cyan = Color(rgb: 0x5BD7FF)
    static let violet = Color(rgb: 0x7773FF)
    static let muted = Color(rgb: 0xAEC1DA)
    static let danger = Color(rgb: 0xFF8F9D)
    static let success = Color(rgb: 0x6BEBBB)
    static let inset: CGFloat = 16
    static let radius: CGFloat = 22

    static var background: some View {
        night.overlay(alignment: .topTrailing) {
            RadialGradient(colors: [Color(rgb: 0x113B67).opacity(0.85), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 470)
        }
        .ignoresSafeArea()
    }
}

extension Color {
    fileprivate init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

struct GlassPanel: ViewModifier {
    var accent = CarStreamTheme.blue
    var prominent = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: CarStreamTheme.radius)
        content
            .background {
                shape.fill(CarStreamTheme.panel)
                    .overlay {
                        shape.fill(LinearGradient(
                            colors: [accent.opacity(prominent ? 0.30 : 0.10), .clear, .black.opacity(0.34)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ))
                    }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [accent.opacity(prominent ? 0.72 : 0.36), accent.opacity(0.10),
                                            accent.opacity(prominent ? 0.50 : 0.16)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1
                )
                .allowsHitTesting(false)
            }
    }
}

struct CarStreamButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        let colors: [Color] = destructive
            ? [Color(rgb: 0xC13955), Color(rgb: 0x8C213E)]
            : [Color(rgb: 0x086BCB), Color(rgb: 0x104CA4)]
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 15))
            .overlay {
                RoundedRectangle(cornerRadius: 15)
                    .strokeBorder(.white.opacity(0.20))
                    .allowsHitTesting(false)
            }
            .shadow(color: colors[0].opacity(configuration.isPressed ? 0 : 0.26), radius: 12, y: 3)
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.48)
    }
}

struct StatusIndicator: View {
    let title: String
    var tint = CarStreamTheme.cyan

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(tint).frame(width: 7, height: 7)
                .shadow(color: tint.opacity(0.68), radius: 5)
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(tint.opacity(0.10), in: Capsule())
    }
}

struct CarStreamEmpty: View {
    let title: String
    let icon: String
    let message: String

    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: icon).font(.title2).foregroundStyle(CarStreamTheme.cyan)
                .accessibilityHidden(true)
            Text(title).font(.headline)
            Text(message).font(.subheadline).foregroundStyle(CarStreamTheme.muted)
        }
        .multilineTextAlignment(.center)
        .padding(22)
        .frame(maxWidth: .infinity)
        .modifier(GlassPanel())
    }
}

extension View {
    func carStreamPage(_ title: String) -> some View {
        background(CarStreamTheme.background)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(CarStreamTheme.night, for: .navigationBar)
    }
}
