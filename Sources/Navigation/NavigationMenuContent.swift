import Foundation

struct NavigationMenuItem: Equatable {
    let title: String
    let detail: String
}

/// A completion from an old connection must never affect a reconnected scene.
struct NavigationMenuTransition {
    private var connected = false
    private var pending: UUID?
    mutating func connect() { connected = true; pending = nil }
    mutating func disconnect() { connected = false; pending = nil }
    mutating func begin() -> UUID? {
        guard connected, pending == nil else { return nil }
        let token = UUID(); pending = token; return token
    }
    @discardableResult mutating func finish(_ token: UUID) -> Bool {
        guard connected, pending == token else { return false }
        pending = nil; return true
    }
}

enum NavigationDestinationDecision: Equatable {
    case preview, requestConfirmation, replaceAndPreview
    static func decide(guiding: Bool, currentRevision: Int, confirmedRevision: Int?) -> Self {
        if !guiding { return .preview }
        return confirmedRevision == currentRevision ? .replaceAndPreview : .requestConfirmation
    }
}

/// Display projections of the existing model, not a second navigation/diagnostics model.
enum NavigationMenuContent {
    static func readiness(connected: Bool, configured: Bool, windowAvailable: Bool) -> [NavigationMenuItem] {
        [.init(title: "CarPlay", detail: connected ? "Scene connected" : "Disconnected"),
         .init(title: "Navigation scene", detail: configured ? "Configured" : "Not configured"),
         .init(title: "Navigation window", detail: windowAvailable ? "Provided by system" : "Not available")]
    }
    static func routeItems(destination: String?, distance: Double?, remainingTime: Double?, nextManeuver: String?) -> [NavigationMenuItem] {
        guard let destination else { return [.init(title: "No route", detail: "Search for a destination to prepare a route.")] }
        return [.init(title: "Destination", detail: destination),
                .init(title: "Remaining distance", detail: distanceText(distance)),
                .init(title: "Estimated remaining time", detail: timeText(remainingTime)),
                .init(title: "Next maneuver", detail: nextManeuver ?? "Not available yet")]
    }

    static func gps(accuracy: Double?, age: Double?, usable: Bool) -> String {
        guard let accuracy, accuracy.isFinite, accuracy >= 0,
              let age, age.isFinite, age >= -2 else { return "No valid location fix" }
        return "±\(Int(min(accuracy, 1_000_000))) m · \(Int(min(max(0, age), 1_000_000))) s old · \(usable ? "usable" : "not usable")"
    }

    private static func distanceText(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return "Not available" }
        return value >= 1_000 ? String(format: "%.1f km", value / 1_000) : "\(Int(value.rounded())) m"
    }
    private static func timeText(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return "Not available" }
        return "About \(Int(min(ceil(value / 60), 1_000_000))) min"
    }
}
