#if CARSTREAM_NAVIGATION_ADAPTER
import CarPlay
import MapKit
import UIKit

/// Owns templates only. The scene keeps ownership of the map and guidance session.
@MainActor
final class NavigationCarPlayMenuCoordinator {
    private weak var controller: CPInterfaceController?
    private let root: CPMapTemplate
    private let model: NavigationModel
    private let diagnostics: NavigationDiagnostics
    private let history: NavigationRecentDestinations
    private let search: () -> Void
    private var transition = NavigationMenuTransition()
    private var menu: CPGridTemplate?
    private var navigationTools: CPGridTemplate?
    private var recents: CPListTemplate?
    private var details: CPInformationTemplate?
    private var detailsHasRoute = false
    private var directions: CPListTemplate?
    private var diagnosticList: CPListTemplate?

    init(controller: CPInterfaceController, root: CPMapTemplate, model: NavigationModel,
         diagnostics: NavigationDiagnostics, history: NavigationRecentDestinations = .shared,
         search: @escaping () -> Void) {
        self.controller = controller; self.root = root; self.model = model
        self.diagnostics = diagnostics; self.history = history; self.search = search
        transition.connect()
    }

    func disconnect() {
        transition.disconnect(); controller = nil
        menu = nil; recents = nil; details = nil; directions = nil; diagnosticList = nil
        navigationTools = nil
    }

    func showMenu() {
        push(from: root) {
            let buttons = [featureButton(.navigation)]
            let template = CPGridTemplate(title: "YolStream", gridButtons: buttons)
            template.trailingNavigationBarButtons = [CPBarButton(title: "Nav Tools") { [weak self] _ in
                self?.showNavigationTools()
            }]
            menu = template
            return template
        }
    }

    private func featureButton(_ feature: YolStreamFeature) -> CPGridButton {
        let image = UIImage(systemName: feature.symbol) ?? UIImage()
        switch feature.navigationCarPlayDestination {
        case .map:
            return CPGridButton(titleVariants: feature.carPlayTitleVariants, image: image) { [weak self] _ in
                guard let self, let menu = self.menu else { return }
                self.backToMap(from: menu)
            }
        case .iPhoneOnly:
            let button = CPGridButton(titleVariants: [feature.title + " · iPhone"] + feature.carPlayTitleVariants,
                                      image: image, handler: nil)
            button.isEnabled = false
            return button
        }
    }

    func returnToMap() {
        guard let current = controller?.topTemplate, current !== root else { return }
        backToMap(from: current)
    }

    private func showNavigationTools() {
        guard let menu else { return }
        push(from: menu) {
            let tools = [
                gridButton("Recent Destinations", short: "Recents", image: "clock.arrow.circlepath") { [weak self] in self?.showRecents() },
                gridButton("Route Details", short: "Route", image: "list.bullet.rectangle") { [weak self] in self?.showDetails() },
                gridButton("Diagnostics", short: "Status", image: "stethoscope") { [weak self] in self?.showDiagnostics() }
            ]
            let template = CPGridTemplate(title: "Navigation Tools", gridButtons: tools)
            template.trailingNavigationBarButtons = [mapButton(from: template)]
            navigationTools = template
            return template
        }
    }

    func showSearch(_ template: CPSearchTemplate) {
        push(from: root, failureMessage: "Destination search could not open.") { template }
    }

    func showStatus(_ message: String) {
        guard let controller, controller.topTemplate === root,
              controller.presentedTemplate == nil, let token = transition.begin() else { return }
        let close = CPAlertAction(title: "OK", style: .default) { _ in }
        let alert = CPAlertTemplate(titleVariants: [message], actions: [close])
        controller.presentTemplate(alert, animated: true) { [weak self] success, error in
            guard let self, self.transition.finish(token) else { return }
            if !success { self.diagnostics.failure(error?.localizedDescription ?? "Could not show navigation status.") }
        }
    }

    private func gridButton(_ title: String, short: String, image: String, action: @escaping () -> Void) -> CPGridButton {
        // These built-in symbols are available on the app's iOS 27 deployment target.
        CPGridButton(titleVariants: [title, short], image: UIImage(systemName: image) ?? UIImage()) { _ in action() }
    }

    func refresh() {
        guard let controller else { return }
        if let details, controller.topTemplate === details {
            details.items = routeItems()
            let hasRoute = model.route != nil
            if detailsHasRoute != hasRoute {
                detailsHasRoute = hasRoute
                details.actions = routeActions(from: details, hasRoute: hasRoute)
            }
        }
        if let diagnosticList, controller.topTemplate === diagnosticList { diagnosticList.updateSections(diagnosticSections()) }
        if let directions, controller.topTemplate === directions { directions.updateSections(directionSections()) }
        // Recents update on entry and Clear History, avoiding replacement of a selected row during a push.
    }

    private func push(from source: CPTemplate,
                      failureMessage: String = "Could not open the CarPlay menu page. Please try again.",
                      makeTemplate: () -> CPTemplate) {
        guard let controller, controller.presentedTemplate == nil,
              controller.templates.first === root, controller.topTemplate === source,
              let token = transition.begin() else { return }
        controller.pushTemplate(makeTemplate(), animated: true) { [weak self] success, error in
            guard let self, self.transition.finish(token) else { return }
            if !success { self.diagnostics.failure(error?.localizedDescription ?? failureMessage) }
            self.refresh()
        }
    }

    /// This path has no trip-changing operations. Pop only; never reinstall a root.
    func backToMap(from source: CPTemplate, then completion: @escaping () -> Void = {}) {
        guard let controller, controller.presentedTemplate == nil, controller.topTemplate === source,
              controller.templates.first === root, let token = transition.begin() else { return }
        controller.popToRootTemplate(animated: true) { [weak self] success, error in
            guard let self, self.transition.finish(token) else { return }
            if success { completion() }
            else { self.diagnostics.failure(error?.localizedDescription ?? "Could not return to the navigation map. Please try again.") }
        }
    }

    private func mapButton(from template: CPTemplate) -> CPBarButton {
        CPBarButton(title: "Back to Map") { [weak self, weak template] _ in
            guard let template else { return }
            self?.backToMap(from: template)
        }
    }

    private func showRecents() {
        guard let navigationTools else { return }
        push(from: navigationTools) {
            let list = CPListTemplate(title: "Recent Destinations", sections: recentSections())
            list.emptyViewTitleVariants = ["No recent destinations"]
            list.emptyViewSubtitleVariants = ["Start a navigation trip to save its destination here."]
            list.leadingNavigationBarButtons = [CPBarButton(title: "Clear History") { [weak self] _ in self?.confirmClearHistory() }]
            list.trailingNavigationBarButtons = [mapButton(from: list)]
            recents = list
            return list
        }
    }

    private func recentSections() -> [CPListSection] {
        var sections: [CPListSection] = []
        if let error = history.errorMessage { sections.append(CPListSection(items: [readOnlyRow("History", error)])) }
        let rows = history.destinations.map { destination in
            let row = CPListItem(text: destination.name, detailText: destination.subtitle)
            row.handler = { [weak self] _, completion in
                defer { completion() }
                self?.select(destination)
            }
            return row
        }
        if !rows.isEmpty { sections.append(CPListSection(items: rows)) }
        return sections
    }

    private func select(_ destination: RecentNavigationDestination) {
        guard let recents, controller?.topTemplate === recents else { return }
        if model.isGuiding {
            let revision = model.routeRevision
            confirm("Replace the current trip?", actionTitle: "Stop Trip & Preview") { [weak self] in
                self?.preparePreview(destination, confirmedRevision: revision)
            }
        } else { preparePreview(destination, confirmedRevision: nil) }
    }

    private func preparePreview(_ destination: RecentNavigationDestination, confirmedRevision: Int?) {
        guard let recents else { return }
        backToMap(from: recents) { [weak self] in
            guard let self else { return }
            // Recheck after the asynchronous transition in case the trip changed on iPhone.
            switch NavigationDestinationDecision.decide(guiding: self.model.isGuiding,
                currentRevision: self.model.routeRevision, confirmedRevision: confirmedRevision) {
            case .requestConfirmation:
                self.showStatus("The active trip changed. Select the recent destination again to replace it.")
            case .preview: self.preview(destination)
            case .replaceAndPreview:
                self.model.stop() // Only an explicitly confirmed replacement reaches this path.
                self.preview(destination)
            }
        }
    }

    private func preview(_ destination: RecentNavigationDestination) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: destination.latitude, longitude: destination.longitude)))
        item.name = destination.name
        model.preview(item) // The existing engine calculates a preview; it never auto-starts.
    }

    private func confirmClearHistory() {
        confirm("Clear all recent destinations?", actionTitle: "Clear History") { [weak self] in
            guard let self else { return }
            if !self.history.clear(), let error = self.history.errorMessage { self.diagnostics.failure(error) }
            self.recents?.updateSections(self.recentSections())
        }
    }

    private func confirm(_ message: String, actionTitle: String, action: @escaping () -> Void) {
        guard let recents else { return }
        push(from: recents, failureMessage: "The confirmation could not be displayed.") {
            let cancel = CPListItem(text: "Cancel", detailText: nil)
            let proceed = CPListItem(text: actionTitle, detailText: nil)
            let list = CPListTemplate(title: message, sections: [CPListSection(items: [cancel, proceed])])
            cancel.handler = { [weak self, weak list] _, completion in
                completion()
                guard let list else { return }
                self?.closeConfirmation(from: list)
            }
            proceed.handler = { [weak self, weak list] _, completion in
                completion()
                guard let list else { return }
                self?.closeConfirmation(from: list, then: action)
            }
            return list
        }
    }

    private func closeConfirmation(from confirmation: CPListTemplate, then action: @escaping () -> Void = {}) {
        guard let controller, controller.topTemplate === confirmation,
              controller.presentedTemplate == nil, let token = transition.begin() else { return }
        controller.popTemplate(animated: true) { [weak self] success, error in
            guard let self, self.transition.finish(token) else { return }
            if success { action() }
            else { self.diagnostics.failure(error?.localizedDescription ?? "The confirmation could not be closed.") }
        }
    }

    private func showDetails() {
        guard let navigationTools else { return }
        push(from: navigationTools) {
            let template = CPInformationTemplate(title: "Route Details", layout: .leading, items: routeItems(), actions: [])
            detailsHasRoute = model.route != nil
            template.actions = routeActions(from: template, hasRoute: detailsHasRoute)
            details = template
            return template
        }
    }

    private func routeItems() -> [CPInformationItem] {
        NavigationMenuContent.routeItems(destination: model.route == nil ? nil : model.destination?.name ?? "Destination",
            distance: model.progress?.remaining ?? model.route?.distance,
            remainingTime: model.progress?.remainingTime ?? model.route?.expectedTravelTime,
            nextManeuver: model.isGuiding ? model.instruction : model.plan?.instructions.first?.text)
            .map { CPInformationItem(title: $0.title, detail: $0.detail) }
    }

    private func routeActions(from template: CPInformationTemplate, hasRoute: Bool) -> [CPTextButton] {
        let map = CPTextButton(title: "Back to Map", textStyle: .normal) { [weak self, weak template] _ in
            guard let template else { return }
            self?.backToMap(from: template)
        }
        if !hasRoute {
            let search = CPTextButton(title: "Search Destination", textStyle: .normal) { [weak self, weak template] _ in
                guard let template else { return }
                self?.backToMap(from: template) { [weak self] in self?.search() }
            }
            return [search, map]
        }
        return [CPTextButton(title: "Directions", textStyle: .normal) { [weak self] _ in self?.showDirections() }, map]
    }

    private func showDirections() {
        guard let details else { return }
        push(from: details) {
            let list = CPListTemplate(title: "Directions", sections: directionSections())
            list.emptyViewTitleVariants = ["No route directions"]
            list.emptyViewSubtitleVariants = ["Return to the map and choose a destination."]
            list.trailingNavigationBarButtons = [mapButton(from: list)]
            directions = list
            return list
        }
    }

    private func directionSections() -> [CPListSection] {
        let steps = model.plan?.instructions ?? []
        let first = model.progress?.instructionIndex ?? 0
        let limit = max(0, CPListTemplate.maximumItemCount)
        let rows = steps.dropFirst(min(first, steps.count)).prefix(limit).map {
            readOnlyRow($0.text, "\(Int($0.distanceFromStart)) m from route start")
        }
        return rows.isEmpty ? [] : [CPListSection(items: rows)]
    }

    private func showDiagnostics() {
        guard let navigationTools else { return }
        push(from: navigationTools) {
            let list = CPListTemplate(title: "Navigation Diagnostics", sections: diagnosticSections())
            list.leadingNavigationBarButtons = [CPBarButton(title: "Refresh") { [weak self, weak list] _ in
                guard let self else { return }; list?.updateSections(self.diagnosticSections())
            }]
            list.trailingNavigationBarButtons = [mapButton(from: list)]
            diagnosticList = list
            return list
        }
    }

    private func diagnosticSections() -> [CPListSection] {
        let age = model.location.map { Date().timeIntervalSince($0.timestamp) }
        let rows = NavigationMenuContent.readiness(connected: diagnostics.connected, configured: diagnostics.sceneConfigured,
            windowAvailable: diagnostics.windowAvailable).map { readOnlyRow($0.title, $0.detail) } + [
            readOnlyRow("Map template", diagnostics.templateStatus),
            readOnlyRow("GPS", NavigationMenuContent.gps(accuracy: model.location?.horizontalAccuracy, age: age, usable: model.usableLocation != nil)),
            readOnlyRow("Guidance", "\(model.phase.rawValue.capitalized) · \(diagnostics.sessionStatus)"),
            readOnlyRow("Reroutes", String(model.rerouteCount)),
            readOnlyRow("Latest error", model.errorMessage ?? model.speechError ?? diagnostics.lastError ?? "None")
        ]
        return [CPListSection(items: rows)]
    }

    private func readOnlyRow(_ title: String, _ detail: String) -> CPListItem {
        let row = CPListItem(text: title, detailText: detail)
        row.isEnabled = false
        return row
    }
}
#endif
