import SwiftUI

struct DashboardCard: View {
    let title: String
    let subtitle: String
    let icon: String
    let accent: Color
    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: icon).font(.system(size: 38, weight: .medium))
                .foregroundStyle(accent).frame(width: 60).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.title2.bold()).foregroundStyle(.white)
                Text(subtitle).font(.subheadline).foregroundStyle(CarStreamTheme.muted)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.headline).foregroundStyle(.white).accessibilityHidden(true)
        }
        .padding(20).frame(minHeight: 118)
        .modifier(GlassPanel(accent: accent, prominent: true))
        .contentShape(.rect(cornerRadius: CarStreamTheme.radius))
        .accessibilityElement(children: .combine)
    }
}
