/// The single owner of browser feature state and the WKWebView. A future
/// supported external surface must observe this same instance; none is enabled today.
@MainActor
final class YolStreamBrowserScene {
    static let shared = YolStreamBrowserScene()
    let feature: YolStreamBrowserFeature
    let engine: YolStreamBrowserEngine

    private init() {
        let engine = YolStreamBrowserEngine()
        self.engine = engine
        self.feature = YolStreamBrowserFeature(rendering: engine)
    }
}
