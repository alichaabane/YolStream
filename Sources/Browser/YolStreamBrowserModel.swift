import Foundation
import Observation

/// Resolved browser input: a direct HTTPS address or a Google search.
enum BrowserDestination: Equatable, Sendable {
    case address(URL)
    case search(query: String, url: URL)

    var url: URL {
        switch self {
        case .address(let url): url
        case .search(_, let url): url
        }
    }

    static let youTube = URL(string: "https://m.youtube.com")!
    static let google = URL(string: "https://www.google.com")!
    static let tikTok = URL(string: "https://www.tiktok.com")!

    static func resolve(_ input: String) -> BrowserDestination? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        if value.contains("://") { return explicitAddress(value) }
        if looksLikeHost(value) {
            guard let url = URL(string: "https://" + value), let host = url.host, !host.isEmpty else { return nil }
            return .address(url)
        }
        if value.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:"#, options: .regularExpression) != nil { return nil }
        return googleSearch(value)
    }

    private static func explicitAddress(_ value: String) -> BrowserDestination? {
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              components.user == nil, components.password == nil,
              let host = components.host, !host.isEmpty else { return nil }
        var normalized = components
        normalized.scheme = "https"
        guard let url = normalized.url else { return nil }
        return .address(url)
    }

    private static func looksLikeHost(_ value: String) -> Bool {
        guard !value.contains(where: { $0.isWhitespace }), value.contains(".") else { return false }
        guard !value.hasPrefix("."), !value.hasSuffix(".") else { return false }
        return value.range(of: #"^[A-Za-z0-9][A-Za-z0-9.-]*(?::[0-9]{1,5})?(?:[/?#].*)?$"#,
                           options: .regularExpression) != nil
    }

    private static func googleSearch(_ value: String) -> BrowserDestination? {
        var components = URLComponents(string: "https://www.google.com/search")
        components?.queryItems = [URLQueryItem(name: "q", value: value)]
        guard let url = components?.url else { return nil }
        return .search(query: value, url: url)
    }
}

struct BrowserFavorite: Codable, Identifiable, Equatable, Sendable {
    let name: String
    let url: URL
    var id: String { url.absoluteString }
}

struct BrowserFavoritesStore {
    static let storageKey = "YolStreamBrowserFavorites.v1"
    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = BrowserFavoritesStore.storageKey) {
        self.defaults = defaults
        self.key = key
    }

    func load() -> [BrowserFavorite] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([BrowserFavorite].self, from: data) else { return [] }
        var seen = Set<String>()
        let valid = decoded.filter { favorite in
            favorite.url.scheme?.lowercased() == "https" &&
            !favorite.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            seen.insert(favorite.url.absoluteString).inserted
        }
        return Array(valid.prefix(20))
    }

    func save(_ favorites: [BrowserFavorite]) {
        guard let data = try? JSONEncoder().encode(Array(favorites.prefix(20))) else { return }
        defaults.set(data, forKey: key)
    }
}

struct BrowserRenderingUpdate: Equatable, Sendable {
    let url: URL?
    let title: String
    let progress: Double
    let isLoading: Bool
    let canGoBack: Bool
    let canGoForward: Bool
}

@MainActor
protocol BrowserRenderingDelegate: AnyObject {
    func browserRenderingDidStart()
    func browserRenderingDidUpdate(_ update: BrowserRenderingUpdate)
    func browserRenderingDidFail(_ message: String)
    func browserRenderingDidFinish()
}

@MainActor
protocol BrowserRendering: AnyObject {
    var delegate: (any BrowserRenderingDelegate)? { get set }
    func loadStartPage()
    func load(_ url: URL)
    func goBack()
    func goForward()
    func reload()
    func stopLoading()
    func pauseMedia()
}

enum BrowserCommand: Equatable, Sendable {
    case back
    case forward
    case refresh
    case stop
    case home
    case fullscreen(Bool)
    case open(BrowserDestination)
    case toggleFavorite
}

/// A documented assessment, not a receiver capability guess. No public CarPlay
/// template hosts WKWebView or arbitrary web content in this app's configuration.
struct BrowserCarPlayAssessment: Equatable {
    let isBrowserSurfaceSupported: Bool
    let title: String
    let explanation: String
    let facts: [String]

    static func current(connected: Bool, receiverVideoCapability: Bool?) -> BrowserCarPlayAssessment {
        let capability: String
        switch receiverVideoCapability {
        case .some(true): capability = "Reported supported"
        case .some(false): capability = "Reported unsupported"
        case .none: capability = "Unknown"
        }
        return BrowserCarPlayAssessment(
            isBrowserSurfaceSupported: false,
            title: "CarPlay browser unavailable",
            explanation: "Apple's public CarPlay APIs do not host WKWebView or arbitrary web content. The Navigation entitlement provides map content through CPWindow. A separate Video entitlement authorizes system presentation of AVPlayer media items, not a live web page; YolStream does not have that entitlement for this app. Even a receiver that reports media video support does not authorize browser content. The browser and its controls remain on the iPhone.",
            facts: [
                "CarPlay session: \(connected ? "Connected" : "Not connected")",
                "Receiver media video capability: \(capability)",
                "CarPlay entitlement: Navigation only",
                "Supported CarPlay browser surface: None"
            ])
    }
}

@MainActor
@Observable
final class YolStreamBrowserFeature: BrowserRenderingDelegate {
    private(set) var currentURL: URL?
    private(set) var pageTitle = ""
    private(set) var isLoading = false
    private(set) var estimatedProgress = 0.0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var errorMessage: String?
    private(set) var isFullscreen = false
    private(set) var favorites: [BrowserFavorite]
    private(set) var history: [BrowserFavorite]

    @ObservationIgnored private let rendering: any BrowserRendering
    @ObservationIgnored private let favoritesStore: BrowserFavoritesStore
    @ObservationIgnored private let historyStore: BrowserFavoritesStore
    @ObservationIgnored private var hasStarted = false

    init(rendering: any BrowserRendering, favoritesStore: BrowserFavoritesStore = BrowserFavoritesStore(),
         historyStore: BrowserFavoritesStore = BrowserFavoritesStore(key: "YolStreamBrowserHistory.v1")) {
        self.rendering = rendering
        self.favoritesStore = favoritesStore
        self.favorites = favoritesStore.load()
        self.historyStore = historyStore
        self.history = historyStore.load()
        rendering.delegate = self
    }

    var displayTitle: String {
        if !pageTitle.isEmpty { return pageTitle }
        if let host = currentURL?.host, !host.isEmpty { return host }
        return "Browser"
    }

    var isCurrentPageFavorite: Bool {
        guard let currentURL else { return false }
        return favorites.contains { $0.url == currentURL }
    }

    func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        pageTitle = YolStreamBrowserStartPage.title
        rendering.loadStartPage()
    }

    @discardableResult
    func submit(_ input: String) -> BrowserDestination? {
        guard let destination = BrowserDestination.resolve(input) else {
            errorMessage = "Enter a web address or search term."
            return nil
        }
        apply(.open(destination))
        return destination
    }

    func apply(_ command: BrowserCommand) {
        switch command {
        case .back:
            rendering.goBack()
        case .forward:
            rendering.goForward()
        case .refresh:
            if currentURL == nil { goHome() } else { rendering.reload() }
        case .stop:
            rendering.stopLoading()
            isLoading = false
            estimatedProgress = 0
        case .home:
            goHome()
        case .fullscreen(let value):
            isFullscreen = value
        case .open(let destination):
            open(destination)
        case .toggleFavorite:
            toggleFavorite()
        }
    }

    func open(_ destination: BrowserDestination) {
        guard destination.url.scheme?.lowercased() == "https" else {
            errorMessage = "Only HTTPS web addresses are supported."
            return
        }
        errorMessage = nil
        rendering.load(destination.url)
    }

    func open(_ url: URL) { open(.address(url)) }

    func goHome() {
        errorMessage = nil
        currentURL = nil
        pageTitle = YolStreamBrowserStartPage.title
        rendering.loadStartPage()
    }

    func dismissError() { errorMessage = nil }

    func toggleFavorite() {
        guard let currentURL, currentURL.scheme?.lowercased() == "https" else { return }
        if let index = favorites.firstIndex(where: { $0.url == currentURL }) {
            favorites.remove(at: index)
        } else {
            let title = pageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = title.isEmpty ? (currentURL.host ?? "Page") : title
            favorites.insert(BrowserFavorite(name: name, url: currentURL), at: 0)
            if favorites.count > 20 { favorites.removeLast(favorites.count - 20) }
        }
        favoritesStore.save(favorites)
    }

    func removeFavorite(_ favorite: BrowserFavorite) {
        favorites.removeAll { $0.id == favorite.id }
        favoritesStore.save(favorites)
    }

    func removeFavorites(at offsets: IndexSet) {
        for index in offsets.sorted(by: >) where favorites.indices.contains(index) {
            favorites.remove(at: index)
        }
        favoritesStore.save(favorites)
    }

    func browserDidDisappear() { rendering.pauseMedia() }

    func browserRenderingDidStart() {
        isLoading = true
        estimatedProgress = 0
        errorMessage = nil
    }

    func browserRenderingDidUpdate(_ update: BrowserRenderingUpdate) {
        currentURL = update.url
        pageTitle = update.title
        estimatedProgress = update.progress
        isLoading = update.isLoading
        canGoBack = update.canGoBack
        canGoForward = update.canGoForward
    }

    func browserRenderingDidFail(_ message: String) {
        isLoading = false
        estimatedProgress = 0
        errorMessage = message
    }

    func browserRenderingDidFinish() {
        // Keep page addresses useful without persisting signed query parameters.
        guard let currentURL, var page = URLComponents(url: currentURL, resolvingAgainstBaseURL: false),
              page.scheme?.lowercased() == "https", let host = page.host else { return }
        page.user = nil
        page.password = nil
        page.query = nil
        page.fragment = nil
        guard let url = page.url else { return }
        history.removeAll { $0.url == url }
        history.insert(.init(name: host, url: url), at: 0)
        if history.count > 20 { history.removeLast(history.count - 20) }
        historyStore.save(history)
    }

    func clearHistory() {
        history = []
        historyStore.save([])
    }
}
