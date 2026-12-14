import Combine
import OSLog
import SwiftUI

@MainActor
final class NavigationDiagnostics: ObservableObject {
    static let shared = NavigationDiagnostics()
    static let logger = Logger(subsystem: "org.yolstream.navigationlab", category: "CarPlayNavigation")
    @Published var connected = false
    @Published var windowAvailable = false
    @Published var windowClass = "Not provided"
    @Published var mapControllerClass = "Not attached"
    @Published var templateStatus = "Not initialized"
    @Published var lastError: String?
    @Published var videoCapability: Bool?
    @Published var sessionStatus = "No car guidance session"
    var returnToMap: (() -> Void)?
    var sceneConfigured: Bool {
        let manifest = Bundle.main.infoDictionary?["UIApplicationSceneManifest"] as? [String: Any]
        let configs = manifest?["UISceneConfigurations"] as? [String: Any]
        let entries = configs?["CPTemplateApplicationSceneSessionRoleApplication"] as? [[String: Any]]
        let delegate = entries?.first?["UISceneDelegateClassName"] as? String
        return delegate?.hasSuffix(".NavigationCarPlaySceneDelegate") == true
    }
    func failure(_ message: String) {
        lastError = message
        Self.logger.error("\(message, privacy: .private)")
    }
}

struct NavigationDiagnosticsView: View {
    @ObservedObject var model: NavigationModel
    @ObservedObject private var car = NavigationDiagnostics.shared
    var body: some View {
        List {
            Section("Navigation scene") {
                Text(Bundle.main.bundleIdentifier ?? "YolStream")
                LabeledContent("Main scene", value: car.sceneConfigured ? "Navigation scene registered" : "Phone-only · no navigation registration")
                LabeledContent("CarPlay connection", value: car.connected ? "Scene connected" : "No scene connection")
                LabeledContent("CPWindow", value: car.windowAvailable ? "Provided by system" : "Not provided")
                LabeledContent("Window runtime class", value: car.windowClass)
                LabeledContent("Map controller class", value: car.mapControllerClass)
                LabeledContent("Root template", value: car.templateStatus)
                LabeledContent("Car guidance", value: car.sessionStatus)
                LabeledContent("Native media video capability", value: car.videoCapability.map { $0 ? "Reported supported" : "Reported unsupported" } ?? "Unknown")
                if let error = car.lastError { Text(error).foregroundStyle(.orange) }
                Text("The navigation window displays map content. Receiver observations verify whether the route preview is visible.")
                Text("Native video capability applies to the system video destination.")
            }
            Section("Route and GPS") {
                LabeledContent("Phase", value: model.phase.rawValue)
                LabeledContent("GPS", value: model.locationStatus)
                TimelineView(.periodic(from: .now, by: 2)) { _ in
                    LabeledContent("Fix age", value: model.location.map { "\(Int(Date().timeIntervalSince($0.timestamp))) s" } ?? "No fix")
                }
                LabeledContent("Reroutes requested", value: "\(model.rerouteCount)")
                if let progress = model.progress {
                    LabeledContent("Distance from route", value: "\(Int(progress.distanceFromRoute)) m")
                    LabeledContent("Remaining", value: "\(Int(progress.remaining)) m")
                    LabeledContent("Off route", value: progress.isOffRoute ? "Yes" : "No")
                }
                if let error = model.errorMessage { Text(error).foregroundStyle(.orange) }
                if let error = model.speechError { Text(error).foregroundStyle(.orange) }
                Text("Route positions, destination queries, and coordinates are not logged. Initial routes and reroutes require MapKit network access.")
            }
        }.navigationTitle("Navigation diagnostics")
    }
}
