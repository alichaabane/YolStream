import SwiftUI
import WebKit

/// Controls and presentation for the shared browser. Rendering lives in
/// YolStreamBrowserEngine; feature state lives in YolStreamBrowserFeature.
@MainActor
struct YolStreamBrowserView: View {
    @Environment(YolStreamSession.self) private var session
    @Environment(\.scenePhase) private var phase
    @State private var feature = YolStreamBrowserScene.shared.feature
    @ObservedObject private var car = NavigationDiagnostics.shared
    @State private var address = ""
    @State private var showFavorites = false
    @State private var showInfo = false
    @State private var showHistory = false
    @State private var showTrackpad = false
    @State private var showDirectPlayer = false
    @State private var previousDrag = CGSize.zero
    @State private var pageAvailable = false
    @State private var webPlayback: WKMediaPlaybackState = .none
    @FocusState private var addressFocused: Bool

    private var engine: YolStreamBrowserEngine { YolStreamBrowserScene.shared.engine }

    var body: some View {
        VStack(spacing: 0) {
            if !feature.isFullscreen { chrome.disabled(!pageAvailable) }
            ZStack(alignment: .top) {
                if pageAvailable {
                    BrowserWebSurface(webView: engine.webView)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Text(session.message ?? "Waiting for the current source to stop.")
                        .font(.footnote).padding(16)
                }
                if feature.isLoading {
                    ProgressView(value: feature.estimatedProgress)
                        .progressViewStyle(.linear)
                        .tint(CarStreamTheme.cyan)
                }
                if let error = feature.errorMessage { errorBanner(error) }
                if feature.isFullscreen { fullscreenExit }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !feature.isFullscreen {
                if showTrackpad, pageAvailable { trackpad }
                bottomToolbar.disabled(!pageAvailable)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CarStreamTheme.background)
        .navigationTitle(feature.isFullscreen ? "" : feature.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(CarStreamTheme.night, for: .navigationBar)
        .toolbar(feature.isFullscreen ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(feature.isFullscreen)
        .onAppear {
            startBrowser()
            if address.isEmpty { address = feature.currentURL?.absoluteString ?? "" }
        }
        .onChange(of: feature.currentURL) { _, url in
            guard !addressFocused else { return }
            address = url?.absoluteString ?? ""
        }
        .onDisappear {
            feature.browserDidDisappear()
            if feature.isFullscreen { feature.apply(.fullscreen(false)) }
        }
        .sheet(isPresented: $showFavorites) { favoritesSheet }
        .sheet(isPresented: $showInfo) { infoSheet }
        .sheet(isPresented: $showHistory) { historySheet }
        .navigationDestination(isPresented: $showDirectPlayer) { YolStreamPlayerView() }
        .task(id: pageAvailable && phase == .active && !showDirectPlayer) {
            guard pageAvailable, phase == .active, !showDirectPlayer else {
                webPlayback = .none
                return
            }
            while !Task.isCancelled {
                let updated: WKMediaPlaybackState = await withCheckedContinuation { continuation in
                    engine.webView.requestMediaPlaybackState { continuation.resume(returning: $0) }
                }
                guard !Task.isCancelled else { return }
                webPlayback = updated
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }

    private func startBrowser() {
        pageAvailable = session.activateBrowserPage()
        if pageAvailable { feature.startIfNeeded() }
    }

    private var chrome: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "globe").foregroundStyle(CarStreamTheme.cyan)
                TextField("Search or enter address", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .focused($addressFocused)
                    .onSubmit { submit() }
                    .accessibilityIdentifier("browser.address")
                if !address.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { address = "" }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(CarStreamTheme.muted)
                }
                Button("Go", systemImage: "arrow.right.circle.fill") { submit() }
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(CarStreamTheme.panel, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(CarStreamTheme.cyan.opacity(0.20)))
            shortcutRow
            if let playbackLabel {
                Text(playbackLabel).font(.caption).foregroundStyle(CarStreamTheme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(CarStreamTheme.night)
    }

    private var playbackLabel: String? {
        switch webPlayback {
        case .none: nil
        case .playing: "Web media playing on iPhone"
        case .paused: "Web media paused"
        case .suspended: "Web media suspended by the system"
        @unknown default: nil
        }
    }

    private var shortcutRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                shortcut("YouTube", icon: "play.rectangle.fill") { open(BrowserDestination.youTube) }
                shortcut("Google", icon: "magnifyingglass") { open(BrowserDestination.google) }
                shortcut("TikTok", icon: "music.note") { open(BrowserDestination.tikTok) }
                shortcut("Local", icon: "house.fill") { feature.apply(.home) }
                shortcut("Favorites", icon: "star.fill") { showFavorites = true }
                shortcut("History", icon: "clock.arrow.circlepath") { showHistory = true }
                shortcut("Trackpad", icon: "hand.draw") { showTrackpad.toggle() }
                shortcut("CarPlay", icon: "car.fill") { showInfo = true }
                if let url = feature.currentURL, YolStreamPlaybackEligibility.isBrowserDirectMedia(url) {
                    shortcut("Play Direct Link", icon: "play.rectangle") {
                        session.openVideo(url, name: "Browser video", source: .browser)
                        showDirectPlayer = session.message == nil
                    }
                }
            }
        }
    }

    private var trackpad: some View {
        Text("Drag to scroll this page")
            .font(.footnote.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 62)
            .background(CarStreamTheme.panel)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    engine.scrollFromTrackpad(dx: value.translation.width - previousDrag.width,
                                             dy: value.translation.height - previousDrag.height)
                    previousDrag = value.translation
                }
                .onEnded { _ in previousDrag = .zero })
            .accessibilityHidden(true)
    }

    private var historySheet: some View {
        NavigationStack {
            List {
                if feature.history.isEmpty { Text("No browsing history").foregroundStyle(.secondary) }
                ForEach(feature.history) { page in
                    Button {
                        showHistory = false
                        open(page.url)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(page.name)
                            if !page.url.path.isEmpty {
                                Text(page.url.path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
                if !feature.history.isEmpty {
                    Button("Clear History", role: .destructive) { feature.clearHistory() }
                }
            }
            .navigationTitle("Browsing History")
            .toolbar { Button("Done") { showHistory = false } }
        }
    }

    private func shortcut(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(CarStreamTheme.panel, in: Capsule())
                .overlay(Capsule().strokeBorder(CarStreamTheme.cyan.opacity(0.18)))
        }
        .buttonStyle(.plain)
    }

    private func submit() {
        addressFocused = false
        guard let destination = feature.submit(address) else { return }
        address = destination.url.absoluteString
    }

    private func open(_ url: URL) {
        addressFocused = false
        address = url.absoluteString
        feature.open(url)
    }

    private var bottomToolbar: some View {
        HStack(spacing: 0) {
            control("Back", icon: "chevron.left", enabled: feature.canGoBack) { feature.apply(.back) }
            control("Forward", icon: "chevron.right", enabled: feature.canGoForward) { feature.apply(.forward) }
            if feature.isLoading {
                control("Stop", icon: "xmark", enabled: true) { feature.apply(.stop) }
            } else {
                control("Refresh", icon: "arrow.clockwise", enabled: true) { feature.apply(.refresh) }
            }
            control("Home", icon: "house.fill", enabled: true) { feature.apply(.home) }
            control("Favorite", icon: feature.isCurrentPageFavorite ? "star.fill" : "star",
                    enabled: feature.currentURL != nil) { feature.apply(.toggleFavorite) }
            control("Fullscreen", icon: "arrow.up.left.and.arrow.down.right", enabled: true) { feature.apply(.fullscreen(true)) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(CarStreamTheme.night)
    }

    private func control(_ title: String, icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? CarStreamTheme.cyan : CarStreamTheme.muted.opacity(0.4))
        .disabled(!enabled)
        .accessibilityLabel(title)
    }

    private var fullscreenExit: some View {
        HStack {
            Spacer()
            Button {
                feature.apply(.fullscreen(false))
            } label: {
                Label("Exit Fullscreen", systemImage: "arrow.down.right.and.arrow.up.left")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .padding(12)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(CarStreamTheme.danger)
            Text(message).font(.footnote).foregroundStyle(.white)
            Spacer(minLength: 0)
            Button("Dismiss", systemImage: "xmark") { feature.dismissError() }
                .labelStyle(.iconOnly)
                .foregroundStyle(CarStreamTheme.muted)
        }
        .padding(10)
        .background(CarStreamTheme.panel.opacity(0.96), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(CarStreamTheme.danger.opacity(0.35)))
        .padding(12)
    }

    private var favoritesSheet: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        feature.apply(.toggleFavorite)
                    } label: {
                        Label(feature.isCurrentPageFavorite ? "Remove Current Page" : "Add Current Page",
                              systemImage: feature.isCurrentPageFavorite ? "star.slash" : "star")
                    }
                    .disabled(feature.currentURL == nil)
                }
                Section("Saved") {
                    if feature.favorites.isEmpty {
                        Text("No favorites yet. Open a page, then add it here.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(feature.favorites) { favorite in
                            Button {
                                showFavorites = false
                                open(favorite.url)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(favorite.name).foregroundStyle(.primary)
                                    Text(favorite.url.host ?? favorite.url.absoluteString)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .onDelete { feature.removeFavorites(at: $0) }
                    }
                }
            }
            .navigationTitle("Favorites")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { showFavorites = false } }
        }
        .presentationDetents([.medium, .large])
    }

    private var assessment: BrowserCarPlayAssessment {
        BrowserCarPlayAssessment.current(connected: car.connected,
                                         receiverVideoCapability: car.videoCapability)
    }

    private var infoSheet: some View {
        NavigationStack {
            List {
                Section {
                    YolStreamCarAvailability(source: .browser)
                    LabeledContent("Status", value: assessment.isBrowserSurfaceSupported ? "Available" : "Unavailable")
                    Text(assessment.explanation)
                        .font(.footnote)
                        .foregroundStyle(CarStreamTheme.muted)
                } header: {
                    Text(assessment.title)
                }
                Section("Observed") {
                    ForEach(assessment.facts, id: \.self) { fact in
                        Text(fact).font(.footnote)
                    }
                }
                Section("Phone-based controls") {
                    Text("The trackpad scrolls this browser on iPhone. Use the web page’s own controls for embedded playback.")
                        .font(.footnote)
                        .foregroundStyle(CarStreamTheme.muted)
                }
                Section("Navigation") {
                    Text("Returning to Navigation does not stop an active route. The browser is a separate iPhone destination and never changes the guidance session.")
                        .font(.footnote)
                        .foregroundStyle(CarStreamTheme.muted)
                }
            }
            .navigationTitle("Browser & CarPlay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { showInfo = false } }
        }
    }
}

private struct BrowserWebSurface: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) { }
}
