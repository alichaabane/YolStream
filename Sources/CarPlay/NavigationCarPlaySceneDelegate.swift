#if CARSTREAM_NAVIGATION_ADAPTER
import CarPlay
import Combine
import MapKit
import OSLog
import UIKit

// Registered only by the optional navigation target.
@MainActor
final class NavigationCarPlaySceneDelegate: NSObject, CPTemplateApplicationSceneDelegate,
                                            CPSearchTemplateDelegate, CPMapTemplateDelegate, CPSessionConfigurationDelegate {
    private let model = NavigationModel.shared
    private let diagnostics = NavigationDiagnostics.shared
    private var controller: CPInterfaceController?
    private var window: CPWindow?
    private var mapController: NavigationMapController?
    private var mapTemplate: CPMapTemplate?
    private var session: CPNavigationSession?
    private var sessionPaused = false
    private var trip: CPTrip?
    private var revision = -1
    private var lastManeuverIndex: Int?
    private var maneuver: CPManeuver?
    private var observation: AnyCancellable?
    private var searchTask: Task<Void, Never>?
    private var configuration: CPSessionConfiguration?
    private var rootReady = false
    private var menuCoordinator: NavigationCarPlayMenuCoordinator?

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController, to window: CPWindow) {
        guard diagnostics.sceneConfigured else {
            diagnostics.failure("Navigation scene rejected: the optional navigation scene configuration is absent.")
            return
        }
        controller = interfaceController
        self.window = window
        configuration = CPSessionConfiguration(delegate: self)
        diagnostics.connected = true
        diagnostics.windowAvailable = true
        diagnostics.windowClass = String(reflecting: type(of: window))
        diagnostics.videoCapability = configuration?.supportsVideoPlayback
        diagnostics.templateStatus = "Installing map template"
        diagnostics.lastError = nil
        let map = NavigationMapController(interactive: false)
        mapController = map
        window.rootViewController = map
        diagnostics.mapControllerClass = String(reflecting: type(of: map))
        let template = CPMapTemplate()
        mapTemplate = template
        template.mapDelegate = self
        template.automaticallyHidesNavigationBar = false
        template.leadingNavigationBarButtons = [
            CPBarButton(title: "Menu") { [weak self] _ in self?.menuCoordinator?.showMenu() },
            CPBarButton(title: "Search") { [weak self] _ in self?.showSearch() }
        ]
        template.trailingNavigationBarButtons = [
            CPBarButton(title: "Stop") { [weak self] _ in self?.model.stop() },
            CPBarButton(title: "Pan") { [weak self] _ in
                self?.mapTemplate?.showPanningInterface(animated: true)
            }
        ]
        let recenter = CPMapButton { [weak self] _ in
            self?.mapController?.followsPosition = true
            self?.refresh()
        }
        recenter.image = UIImage(systemName: "location.fill")
        let zoomIn = CPMapButton { [weak self] _ in
            self?.mapController?.zoom(0.6)
        }
        zoomIn.image = UIImage(systemName: "plus.magnifyingglass")
        let zoomOut = CPMapButton { [weak self] _ in
            self?.mapController?.zoom(1.6)
        }
        zoomOut.image = UIImage(systemName: "minus.magnifyingglass")
        template.mapButtons = [recenter, zoomIn, zoomOut]
        interfaceController.setRootTemplate(template, animated: false) { [weak self] success, error in
            guard let self, self.controller === interfaceController else { return }
            self.rootReady = success
            self.diagnostics.templateStatus = success ? "Map template installed · visual verification pending" : "Map template rejected"
            if !success { self.diagnostics.failure(error?.localizedDescription ?? "CarPlay rejected the navigation root template.") }
            if success {
                self.menuCoordinator = NavigationCarPlayMenuCoordinator(controller: interfaceController, root: template,
                    model: self.model, diagnostics: self.diagnostics, search: { [weak self] in self?.showSearch() })
                self.diagnostics.returnToMap = { [weak self] in
                    self?.menuCoordinator?.returnToMap()
                }
            }
            self.refresh()
        }
        observation = model.objectWillChange.sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        NavigationDiagnostics.logger.info("Navigation scene connected; CPWindow received; visible map not yet verified")
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didDisconnect interfaceController: CPInterfaceController, from window: CPWindow) {
        guard controller === interfaceController else { return }
        menuCoordinator?.disconnect(); menuCoordinator = nil
        diagnostics.returnToMap = nil
        searchTask?.cancel(); searchTask = nil
        observation?.cancel(); observation = nil
        session?.cancelTrip(); session = nil
        window.rootViewController = nil
        controller = nil; self.window = nil; mapTemplate = nil; mapController = nil
        trip = nil; maneuver = nil; revision = -1; lastManeuverIndex = nil; rootReady = false; sessionPaused = false
        configuration = nil
        diagnostics.connected = false; diagnostics.windowAvailable = false
        diagnostics.windowClass = "Not provided"; diagnostics.mapControllerClass = "Not attached"
        diagnostics.videoCapability = nil; diagnostics.templateStatus = "Disconnected"
        diagnostics.sessionStatus = model.isGuiding ? "Car disconnected; phone navigation continues" : "Disconnected"
    }

    private func refresh() {
        guard rootReady, let template = mapTemplate else { return }
        mapController?.render(model)
        if revision != model.routeRevision {
            revision = model.routeRevision
            session?.cancelTrip(); session = nil; sessionPaused = false
            template.hideTripPreviews()
            trip = makeTrip()
            lastManeuverIndex = nil; maneuver = nil
        }
        switch model.phase {
        case .preview:
            if let trip {
                template.showTripPreviews([trip], textConfiguration: nil)
                if let route = model.route {
                    template.updateEstimates(estimates(distance: route.distance, seconds: route.expectedTravelTime), for: trip)
                }
            }
            diagnostics.sessionStatus = "Route preview"
        case .navigating:
            guard let trip else { return }
            if sessionPaused { session?.cancelTrip(); session = nil; sessionPaused = false }
            if session == nil {
                template.hideTripPreviews()
                session = template.startNavigationSession(for: trip)
                lastManeuverIndex = nil; maneuver = nil
            }
            updateManeuver()
            diagnostics.sessionStatus = "Guidance session active · visual verification pending"
        case .rerouting:
            if !sessionPaused { session?.pauseTrip(for: .loading, description: "Recalculating route"); sessionPaused = true }
            diagnostics.sessionStatus = "Recalculating route"
        case .arrived:
            session?.finishTrip(); session = nil; sessionPaused = false
            template.hideTripPreviews()
            diagnostics.sessionStatus = "Arrived"
        case .idle, .calculating:
            session?.cancelTrip(); session = nil; sessionPaused = false
            template.hideTripPreviews()
            diagnostics.sessionStatus = model.phase == .calculating ? "Calculating route" : "No active trip"
        }
        menuCoordinator?.refresh()
    }

    private func makeTrip() -> CPTrip? {
        guard let origin = model.origin, let destination = model.destination, let route = model.route else { return nil }
        let minutes = max(1, Int(route.expectedTravelTime / 60))
        let choice = CPRouteChoice(summaryVariants: ["\(minutes) min"],
                                   additionalInformationVariants: [route.name],
                                   selectionSummaryVariants: ["\(Int(route.distance)) m"])
        return CPTrip(origin: origin, destination: destination, routeChoices: [choice])
    }

    private func updateManeuver() {
        guard let progress = model.progress, let plan = model.plan, let trip else { return }
        let index = progress.instructionIndex ?? max(0, plan.instructions.count - 1)
        guard plan.instructions.indices.contains(index) else { return }
        if lastManeuverIndex != index || maneuver == nil {
            let item = CPManeuver()
            item.instructionVariants = [plan.instructions[index].text]
            item.initialTravelEstimates = estimates(distance: progress.distanceToInstruction, seconds: nil)
            maneuver = item; lastManeuverIndex = index
            session?.upcomingManeuvers = [item]
        }
        if let maneuver { session?.updateEstimates(estimates(distance: progress.distanceToInstruction, seconds: nil), for: maneuver) }
        mapTemplate?.updateEstimates(estimates(distance: progress.remaining, seconds: progress.remainingTime), for: trip)
    }

    private func estimates(distance: Double, seconds: Double?) -> CPTravelEstimates {
        let speed = max(1, model.location?.speed ?? 1)
        return CPTravelEstimates(distanceRemaining: Measurement(value: max(0, distance), unit: UnitLength.meters),
                                timeRemaining: max(0, seconds ?? distance / speed))
    }

    private func showSearch() {
        guard !model.isGuiding else { showStatus(); return }
        let search = CPSearchTemplate()
        search.delegate = self
        menuCoordinator?.showSearch(search)
    }

    func searchTemplate(_ searchTemplate: CPSearchTemplate, updatedSearchText searchText: String,
                        completionHandler: @escaping ([CPListItem]) -> Void) {
        searchTask?.cancel()
        searchTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { completionHandler([]); return }
            guard let self else { completionHandler([]); return }
            let results = await self.model.search(searchText)
            guard !Task.isCancelled, self.controller != nil else { completionHandler([]); return }
            let rows = results.map { destination in
                let row = CPListItem(text: destination.name ?? "Destination", detailText: destination.placemark.title)
                row.userInfo = destination
                return row
            }
            if rows.isEmpty, let error = self.model.searchError {
                let row = CPListItem(text: error, detailText: nil); row.isEnabled = false
                completionHandler([row])
            } else { completionHandler(rows) }
        }
    }

    func searchTemplate(_ searchTemplate: CPSearchTemplate, selectedResult item: CPListItem,
                        completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        guard let destination = item.userInfo as? MKMapItem else { return }
        menuCoordinator?.backToMap(from: searchTemplate) { [weak self] in
            guard let self else { return }
            self.model.preview(destination)
            self.refresh()
            if self.model.errorMessage != nil { self.showStatus() }
        }
    }

    func mapTemplate(_ mapTemplate: CPMapTemplate, startedTrip trip: CPTrip, using routeChoice: CPRouteChoice) { model.start(); refresh() }
    func mapTemplateDidCancelNavigation(_ mapTemplate: CPMapTemplate) { model.stop(); refresh() }
    func sessionConfiguration(_ sessionConfiguration: CPSessionConfiguration,
                              limitedUserInterfacesChanged limitedUserInterfaces: CPLimitableUserInterface) {
        // These limits are not a parked-media permission. This scene remains map-only.
        NavigationDiagnostics.logger.info("CarPlay interface restrictions changed: \(limitedUserInterfaces.rawValue)")
    }
    func mapTemplate(_ mapTemplate: CPMapTemplate, panWith direction: CPMapTemplate.PanDirection) {
        var translation = CGPoint.zero
        if direction.contains(.left) { translation.x += 60 }
        if direction.contains(.right) { translation.x -= 60 }
        if direction.contains(.up) { translation.y += 60 }
        if direction.contains(.down) { translation.y -= 60 }
        mapController?.pan(translation: translation)
    }
    func mapTemplate(_ mapTemplate: CPMapTemplate, didUpdatePanGestureWithTranslation translation: CGPoint, velocity: CGPoint) {
        mapController?.pan(translation: translation)
    }

    private func showStatus() {
        let message = model.errorMessage ?? (model.phase == .arrived ? "You have arrived at your destination." : "\(model.phase.rawValue.capitalized). \(model.locationStatus).")
        menuCoordinator?.showStatus(message)
    }
}
#endif
