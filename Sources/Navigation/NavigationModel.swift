import AVFoundation
import Combine
import CoreLocation
import MapKit
import OSLog

extension CLLocationCoordinate2D {
    var navPoint: NavPoint { NavPoint(latitude: latitude, longitude: longitude) }
}

@MainActor
final class NavigationModel: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = NavigationModel()
    enum Phase: String { case idle, calculating, preview, navigating, rerouting, arrived }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var route: MKRoute?
    @Published private(set) var destination: MKMapItem?
    @Published private(set) var origin: MKMapItem?
    @Published private(set) var plan: NavPlan?
    @Published private(set) var progress: NavProgress?
    @Published private(set) var location: CLLocation?
    @Published private(set) var locationStatus = "Location not requested"
    @Published private(set) var errorMessage: String?
    @Published private(set) var searchError: String?
    @Published private(set) var routeRevision = 0
    @Published var voiceEnabled = true {
        didSet { if !voiceEnabled { speech.stopSpeaking(at: .immediate) } }
    }
    @Published private(set) var speechError: String?
    @Published private(set) var rerouteCount = 0
    private let manager = CLLocationManager()
    private let speech = AVSpeechSynthesizer()
    private var tracker = NavigationTracker()
    private var speechPolicy = NavigationSpeechPolicy()
    private var searchRequest: MKLocalSearch?
    private var searchGeneration = UUID()
    private var directions: MKDirections?
    private var routeTask: Task<Void, Never>?
    private var routeGeneration = UUID()
    private var pendingDestination: MKMapItem?
    private var tracking = false
    private let logger = Logger(subsystem: "org.yolstream.navigationlab", category: "Navigation")

    var isGuiding: Bool { phase == .navigating || phase == .rerouting }
    var instruction: String {
        if phase == .arrived { return "You have arrived" }
        guard let plan, let i = progress?.instructionIndex else { return "Follow the route" }
        return plan.instructions[i].text
    }
    var usableLocation: CLLocation? {
        guard let location, Self.fix(location).isUsable(now: Date().timeIntervalSince1970) else { return nil }
        return location
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 5
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
        // Let speech use its own system audio session; don't reconfigure the shared IPTV session.
        speech.usesApplicationAudioSession = false
    }

    func requestLocationPermission() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        else { startTracking() }
    }

    private func startTracking() {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            if !tracking {
                manager.startUpdatingLocation(); tracking = true
                locationStatus = "Acquiring GPS position"
            }
        case .denied, .restricted:
            locationStatus = "Location access unavailable"
            errorMessage = "Navigation requires location access. No guidance is available."
        case .notDetermined:
            locationStatus = "Location permission required"
            errorMessage = "Location permission has not been granted. Navigation is unavailable."
        @unknown default: locationStatus = "Unknown location authorization"
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse {
            startTracking()
        } else if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            stop()
            location = nil
            locationStatus = "Location access denied"
            errorMessage = "Navigation stopped because location access is unavailable."
        }
    }

    func search(_ query: String) async -> [MKMapItem] {
        searchRequest?.cancel()
        let generation = UUID(); searchGeneration = generation
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { searchError = nil; return [] }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let location = usableLocation {
            request.region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 30_000, longitudinalMeters: 30_000)
        }
        let search = MKLocalSearch(request: request)
        searchRequest = search
        do {
            let result = try await search.start()
            guard searchGeneration == generation, !Task.isCancelled else { return [] }
            searchError = result.mapItems.isEmpty ? "No destinations found. Try a place name or address." : nil
            return Array(result.mapItems.prefix(12))
        } catch {
            guard searchGeneration == generation, !Task.isCancelled else { return [] }
            searchError = "Search failed. Check your internet connection and try again."
            return []
        }
    }

    func preview(_ destination: MKMapItem) {
        guard !isGuiding else { errorMessage = "Stop the current trip before choosing a different destination."; return }
        pendingDestination = destination
        startTracking()
        guard let location = usableLocation else {
            errorMessage = "Waiting for a recent, accurate GPS position before calculating the route."
            return
        }
        pendingDestination = nil
        calculate(to: destination, from: location, resume: false)
    }

    private func calculate(to destination: MKMapItem, from location: CLLocation, resume: Bool) {
        routeTask?.cancel(); directions?.cancel()
        let generation = UUID(); routeGeneration = generation
        self.destination = destination
        pendingDestination = nil
        phase = resume ? .rerouting : .calculating
        errorMessage = nil
        speech.stopSpeaking(at: .immediate)
        if !resume {
            route = nil; plan = nil; progress = nil; origin = nil
            routeRevision += 1
        }
        let origin = MKMapItem(placemark: MKPlacemark(coordinate: location.coordinate))
        let request = MKDirections.Request()
        request.source = origin
        request.destination = destination
        request.transportType = .automobile
        request.requestsAlternateRoutes = false
        let directions = MKDirections(request: request)
        self.directions = directions
        routeTask = Task { @MainActor [weak self] in
            do {
                let response = try await directions.calculate()
                guard let self, self.routeGeneration == generation, !Task.isCancelled else { return }
                guard let route = response.routes.first else { throw NavPlan.InvalidRoute() }
                let plan = try Self.makePlan(route)
                self.origin = origin; self.route = route; self.plan = plan
                self.progress = nil; self.tracker = NavigationTracker(); self.speechPolicy = NavigationSpeechPolicy()
                self.routeRevision += 1
                self.directions = nil; self.routeTask = nil
                self.phase = .preview
                if resume {
                    // A routing response may arrive after a long network delay. Recheck freshness.
                    if self.usableLocation != nil { self.beginGuidance() }
                    else { self.errorMessage = "Route ready. A fresh GPS position is required before guidance can resume." }
                }
            } catch {
                guard let self, self.routeGeneration == generation, !Task.isCancelled else { return }
                self.directions = nil; self.routeTask = nil
                self.phase = resume && self.route != nil ? .navigating : .idle
                self.errorMessage = resume
                    ? "Rerouting failed. The previous route remains visible; check the connection and retry."
                    : "Route calculation failed. Check your internet connection or choose another destination, then retry."
                self.logger.error("Route calculation failed; destination and coordinates omitted")
            }
        }
    }

    func start() {
        guard phase == .preview, let plan, let destination else { return }
        guard let fix = usableLocation else { errorMessage = "A recent accurate GPS position is required to start."; startTracking(); return }
        if fix.coordinate.navPoint.distance(to: plan.points[0]) > 80 {
            calculate(to: destination, from: fix, resume: true)
        } else { beginGuidance() }
    }

    private func beginGuidance() {
        phase = .navigating; errorMessage = nil
        if let destination {
            let coordinate = destination.placemark.coordinate
            NavigationRecentDestinations.shared.record(RecentNavigationDestination(
                name: String((destination.name ?? "Destination").prefix(256)),
                subtitle: String((destination.placemark.title ?? "").prefix(512)),
                latitude: coordinate.latitude, longitude: coordinate.longitude, lastStarted: .now))
        }
        startTracking()
        manager.allowsBackgroundLocationUpdates = true
        if let location = usableLocation { updateGuidance(location) }
    }

    func stop() {
        routeGeneration = UUID(); routeTask?.cancel(); routeTask = nil
        directions?.cancel(); directions = nil; pendingDestination = nil
        speech.stopSpeaking(at: .immediate); speechPolicy.reset()
        manager.allowsBackgroundLocationUpdates = false
        manager.stopUpdatingLocation(); tracking = false
        phase = .idle; route = nil; plan = nil; progress = nil
        destination = nil; origin = nil; errorMessage = nil
        tracker = NavigationTracker(); routeRevision += 1
    }

    func retryRoute() {
        guard let destination, let location = usableLocation else { startTracking(); return }
        calculate(to: destination, from: location, resume: isGuiding)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        let fix = Self.fix(latest)
        guard fix.isUsable(now: Date().timeIntervalSince1970) else {
            locationStatus = "GPS fix rejected: stale or accuracy worse than 40 m"
            return
        }
        guard location.map({ latest.timestamp > $0.timestamp }) ?? true else { return }
        location = latest
        locationStatus = "GPS ±\(Int(latest.horizontalAccuracy)) m"
        if let pending = pendingDestination {
            pendingDestination = nil
            calculate(to: pending, from: latest, resume: false)
        } else if phase == .navigating { updateGuidance(latest) }
    }

    private func updateGuidance(_ location: CLLocation) {
        guard let plan, let result = tracker.update(plan: plan, fix: Self.fix(location), now: Date().timeIntervalSince1970) else { return }
        progress = result
        if result.arrived {
            phase = .arrived
            manager.allowsBackgroundLocationUpdates = false
            manager.stopUpdatingLocation(); tracking = false
            speak("You have arrived at your destination.")
        } else if result.shouldReroute, let destination {
            rerouteCount += 1
            calculate(to: destination, from: location, resume: true)
        } else if let instruction = speechPolicy.announcement(plan: plan, progress: result) {
            speak(instruction)
        }
    }

    private func speak(_ text: String) {
        guard voiceEnabled else { return }
        guard let voice = AVSpeechSynthesisVoice(language: Locale.current.language.languageCode?.identifier ?? "en") else {
            speechError = "No speech voice is available for the current language."; return
        }
        speechError = nil
        speech.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        speech.speak(utterance)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        locationStatus = "GPS unavailable; progress suspended until a valid fix arrives"
        speech.stopSpeaking(at: .immediate)
    }

    private static func fix(_ location: CLLocation) -> NavFix {
        NavFix(point: location.coordinate.navPoint, accuracy: location.horizontalAccuracy,
               timestamp: location.timestamp.timeIntervalSince1970, speed: location.speed)
    }

    private static func makePlan(_ route: MKRoute) throws -> NavPlan {
        var coordinates = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(), count: route.polyline.pointCount)
        route.polyline.getCoordinates(&coordinates, range: NSRange(location: 0, length: coordinates.count))
        let points = coordinates.map(\.navPoint)
        let geometry = try NavPlan(points: points, instructions: [], expectedDuration: route.expectedTravelTime)
        var offset = 0.0
        var instructions: [NavInstruction] = []
        for step in route.steps {
            // Step instructions apply at the beginning of each segment, not its end.
            instructions.append(NavInstruction(text: step.instructions,
                distanceFromStart: min(geometry.length, offset / max(1, route.distance) * geometry.length)))
            offset += step.distance
        }
        instructions.append(NavInstruction(text: "Arrive at your destination", distanceFromStart: geometry.length))
        return try NavPlan(points: points, instructions: instructions, expectedDuration: route.expectedTravelTime)
    }
}
