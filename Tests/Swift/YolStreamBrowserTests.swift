import Foundation

@main
struct YolStreamBrowserTests {
    struct Failure: Error { let message: String }
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw Failure(message: message) }
    }

    @MainActor
    final class FakeRendering: BrowserRendering {
        weak var delegate: (any BrowserRenderingDelegate)?
        private(set) var startPageLoads = 0
        private(set) var loadedURLs: [URL] = []
        private(set) var commands: [String] = []

        func loadStartPage() {
            startPageLoads += 1
            delegate?.browserRenderingDidStart()
        }
        func load(_ url: URL) {
            loadedURLs.append(url)
            delegate?.browserRenderingDidStart()
        }
        func goBack() { commands.append("back") }
        func goForward() { commands.append("forward") }
        func reload() { commands.append("reload") }
        func stopLoading() { commands.append("stop") }
        func pauseMedia() { commands.append("pause") }
    }

    @MainActor
    static func main() throws {
        try destinationTests()
        try favoritesTests()
        try featureTests()
        try assessmentTests()
        try startPageTests()
        print("PASS YolStreamBrowser: address/search, favorites, shared commands, fullscreen, surface assessment and local start page")
    }

    static func destinationTests() throws {
        try check(BrowserDestination.resolve("https://example.com/path?x=1")?.url.absoluteString == "https://example.com/path?x=1",
                  "explicit HTTPS addresses are preserved")
        try check(BrowserDestination.resolve("http://example.com")?.url.absoluteString == "https://example.com",
                  "HTTP addresses are upgraded to HTTPS")
        try check(BrowserDestination.resolve("example.com")?.url.absoluteString == "https://example.com",
                  "bare hosts become HTTPS addresses")
        try check(BrowserDestination.resolve("example.com:8080/path")?.url.absoluteString == "https://example.com:8080/path",
                  "host ports are preserved")
        let search = BrowserDestination.resolve("yolstream browser")
        try check(search?.url.absoluteString.hasPrefix("https://www.google.com/search?q=") == true,
                  "plain text becomes a Google search")
        try check(search?.url.query?.contains("yolstream") == true,
                  "search terms are preserved in the query")
        try check(BrowserDestination.resolve("") == nil, "empty input is rejected")
        try check(BrowserDestination.resolve("mailto:test@example.com") == nil, "non-web schemes are rejected")
        try check(BrowserDestination.resolve("javascript:alert(1)") == nil, "javascript URLs are rejected")
        try check(BrowserDestination.resolve("ftp://example.com") == nil, "unsupported schemes are rejected")
        try check(BrowserDestination.youTube.absoluteString == "https://m.youtube.com", "YouTube shortcut is HTTPS")
        try check(BrowserDestination.google.absoluteString == "https://www.google.com", "Google shortcut is HTTPS")
        try check(BrowserDestination.tikTok.absoluteString == "https://www.tiktok.com", "TikTok shortcut is HTTPS")
    }

    static func favoritesTests() throws {
        let suite = "YolStreamBrowserTests." + UUID().uuidString
        let defaults = try checkUnwrap(UserDefaults(suiteName: suite), "temporary defaults")
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = BrowserFavoritesStore(defaults: defaults)
        try check(store.load().isEmpty, "a new store is empty")

        let first = BrowserFavorite(name: "Example", url: URL(string: "https://example.com")!)
        let duplicate = BrowserFavorite(name: "Renamed", url: URL(string: "https://example.com")!)
        let insecure = BrowserFavorite(name: "Insecure", url: URL(string: "http://example.com")!)
        store.save([first, duplicate, insecure])
        let loaded = store.load()
        try check(loaded.count == 1 && loaded[0].name == "Example",
                  "favorites are deduplicated and non-HTTPS entries are rejected")

        let many = (0..<25).map { BrowserFavorite(name: "Page \($0)", url: URL(string: "https://example.com/\($0)")!) }
        store.save(many)
        try check(store.load().count == 20, "favorites are capped at twenty entries")

        defaults.set(Data("not json".utf8), forKey: BrowserFavoritesStore.storageKey)
        try check(store.load().isEmpty, "corrupt favorites are ignored without crashing")
    }

    @MainActor
    static func featureTests() throws {
        let suite = "YolStreamBrowserTests." + UUID().uuidString
        let defaults = try checkUnwrap(UserDefaults(suiteName: suite), "temporary defaults")
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = BrowserFavoritesStore(defaults: defaults)
        let fake = FakeRendering()
        let historyStore = BrowserFavoritesStore(defaults: defaults, key: "History")
        let feature = YolStreamBrowserFeature(rendering: fake, favoritesStore: store, historyStore: historyStore)

        feature.startIfNeeded()
        feature.startIfNeeded()
        try check(fake.startPageLoads == 1, "the local start page loads once per scene")

        let example = URL(string: "https://example.com")!
        try check(feature.submit("example.com") != nil, "a bare host is accepted")
        try check(fake.loadedURLs.last == example, "the feature sends the resolved URL to the renderer")
        feature.browserRenderingDidUpdate(.init(url: example, title: "Example", progress: 1,
                                                isLoading: false, canGoBack: true, canGoForward: false))
        try check(feature.currentURL == example && feature.displayTitle == "Example",
                  "renderer state reaches the shared feature")
        try check(feature.canGoBack && !feature.canGoForward, "navigation availability reaches the controls")
        let signedURL = URL(string: "https://example.com/watch?token=secret#position")!
        feature.browserRenderingDidUpdate(.init(url: signedURL, title: "Watch", progress: 1,
                                                isLoading: false, canGoBack: true, canGoForward: false))
        feature.browserRenderingDidFinish()
        feature.browserRenderingDidFinish()
        try check(historyStore.load().map(\.url.absoluteString) == ["https://example.com/watch"],
                  "history persists unique completed paths without query credentials or fragments")
        feature.clearHistory()
        try check(feature.history.isEmpty && historyStore.load().isEmpty, "clearing history also updates persistent storage")

        feature.apply(.back)
        feature.apply(.forward)
        feature.apply(.refresh)
        feature.apply(.stop)
        try check(fake.commands == ["back", "forward", "reload", "stop"],
                  "shared commands reach the renderer in order")
        try check(!feature.isLoading && feature.estimatedProgress == 0,
                  "stop clears loading state")

        feature.apply(.fullscreen(true))
        try check(feature.isFullscreen, "fullscreen state is shared")
        feature.apply(.fullscreen(false))
        try check(!feature.isFullscreen, "fullscreen can be exited")

        feature.apply(.toggleFavorite)
        try check(feature.favorites.count == 1 && feature.isCurrentPageFavorite,
                  "the current HTTPS page can be favorited")
        try check(BrowserFavoritesStore(defaults: defaults).load().count == 1,
                  "favorites persist through the store")
        feature.apply(.toggleFavorite)
        try check(feature.favorites.isEmpty && !feature.isCurrentPageFavorite,
                  "favoriting is a toggle")

        feature.browserRenderingDidFail("Test failure")
        try check(feature.errorMessage == "Test failure" && !feature.isLoading,
                  "renderer failures are visible and stop loading")
        feature.dismissError()
        try check(feature.errorMessage == nil, "errors can be dismissed")

        feature.browserDidDisappear()
        try check(fake.commands.last == "pause", "leaving the browser pauses media without clearing state")

        feature.apply(.home)
        try check(feature.currentURL == nil && feature.pageTitle == YolStreamBrowserStartPage.title,
                  "home returns to the local start page")
        try check(fake.startPageLoads == 2, "home reloads the local start page")
    }

    static func assessmentTests() throws {
        let supported = BrowserCarPlayAssessment.current(connected: true, receiverVideoCapability: true)
        try check(!supported.isBrowserSurfaceSupported,
                  "receiver video capability never enables a CarPlay browser surface")
        try check(supported.facts.contains("Receiver media video capability: Reported supported"),
                  "the assessment reports the observed receiver capability")
        try check(supported.facts.contains("CarPlay entitlement: Navigation only"),
                  "the assessment records the Navigation-only entitlement")
        try check(supported.explanation.contains("WKWebView"),
                  "the assessment explains the missing web surface")

        let unsupported = BrowserCarPlayAssessment.current(connected: false, receiverVideoCapability: false)
        try check(!unsupported.isBrowserSurfaceSupported,
                  "a disconnected session also has no browser surface")
        try check(unsupported.facts.contains("CarPlay session: Not connected"),
                  "the assessment reports connection state")
    }

    static func startPageTests() throws {
        try check(YolStreamBrowserStartPage.title == "YolStream Browser Lab", "the start page has a stable title")
        try check(YolStreamBrowserStartPage.html.contains("YolStream Browser Lab"), "the local page contains its title")
        try check(YolStreamBrowserStartPage.html.contains("https://www.google.com"), "the local page links to Google")
        try check(YolStreamBrowserStartPage.html.contains("https://m.youtube.com"), "the local page links to YouTube")
        try check(YolStreamBrowserStartPage.html.contains("https://www.tiktok.com"), "the local page links to TikTok")
        try check(!YolStreamBrowserStartPage.html.contains("http://"), "the local page uses no insecure links")
    }

    static func checkUnwrap<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw Failure(message: message) }
        return value
    }
}
