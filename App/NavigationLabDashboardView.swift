import SwiftUI

private enum PhoneRoute: Hashable {
    case controls
    case diagnostics
}

@MainActor
struct NavigationLabDashboardView: View {
    @Environment(YolStreamSession.self) private var session
    @ObservedObject var model: NavigationModel
    let backToMap: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(YolStreamFeature.allCases, id: \.self) { feature in
                    NavigationLink(value: feature) {
                        DashboardCard(title: feature.title, subtitle: subtitle(for: feature),
                                      icon: feature.symbol, accent: CarStreamTheme.cyan)
                    }
                    .buttonStyle(.plain)
                }
                NavigationLink(value: PhoneRoute.controls) {
                    DashboardCard(title: "Playback Controls", subtitle: "Manage the active source",
                                  icon: "slider.horizontal.3", accent: CarStreamTheme.violet)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: 620)
            .padding(CarStreamTheme.inset)
            .frame(maxWidth: .infinity)
        }
        .carStreamPage("YolStream")
        .toolbar {
            NavigationLink(value: PhoneRoute.diagnostics) {
                Label("Diagnostics", systemImage: "stethoscope")
            }
        }
        .navigationDestination(for: YolStreamFeature.self) { feature in
            switch feature {
            case .navigation:
                NavigationPhoneView(model: model).carStreamPage("Navigation")
            case .iptv:
                IPTVView(playerDestination: { channel, queue in
                    AnyView(YolStreamPlayerView(channel: channel, queue: queue))
                }, recentChannels: session.recentChannels)
            case .youtube:
                YolStreamBrowserView()
            case .localVideos:
                YolStreamLocalVideosView()
            }
        }
        .navigationDestination(for: PhoneRoute.self) { route in
            switch route {
            case .controls:
                YolStreamRemoteView(navigation: model, backToMap: backToMap)
            case .diagnostics:
                List {
                    NavigationLink("Navigation and CarPlay") {
                        NavigationDiagnosticsView(model: model).carStreamPage("Navigation Diagnostics")
                    }
                    #if targetEnvironment(simulator)
                    LabeledContent("External Display", value: "Requires a physical iPhone")
                    #else
                    NavigationLink("External Display") {
                        ExternalDisplayDiagnosticView()
                    }
                    #endif
                }
                .carStreamPage("Diagnostics")
            }
        }
    }

    private func subtitle(for feature: YolStreamFeature) -> String {
        switch feature {
        case .navigation:
            model.isGuiding ? "Continue guidance" : "Find destinations and get directions"
        case .iptv:
            "Import playlists and browse channels"
        case .youtube:
            "Browse websites on iPhone"
        case .localVideos:
            "Play an MP4 from Files or an HTTPS URL"
        }
    }
}
