import MapKit
import SwiftUI

@MainActor
final class NavigationMapController: UIViewController, @preconcurrency MKMapViewDelegate {
    let map = MKMapView()
    private let interactive: Bool
    var followsPosition = true
    private var revision = -1

    init(interactive: Bool) {
        self.interactive = interactive
        super.init(nibName: nil, bundle: nil)
        map.delegate = self
        map.showsUserLocation = true
        map.isScrollEnabled = interactive
        map.isZoomEnabled = interactive
        map.isRotateEnabled = interactive
        map.isPitchEnabled = interactive
        map.showsCompass = true
        map.showsScale = true
        #if CARSTREAM_NAVIGATION_SCREENSHOTS && targetEnvironment(simulator)
        map.accessibilityIdentifier = "navigation.map.loading"
        #endif
    }
    required init?(coder: NSCoder) { fatalError("Use init(interactive:)") }
    override func loadView() {
        #if CARSTREAM_NAVIGATION_ADAPTER && !targetEnvironment(simulator)
        if !interactive {
            let container = UIView()
            map.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(map)
            NSLayoutConstraint.activate([
                map.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                map.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                map.topAnchor.constraint(equalTo: container.topAnchor),
                map.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
            view = container
            return
        }
        #endif
        view = map
    }

    func render(_ model: NavigationModel) {
        loadViewIfNeeded()
        if revision != model.routeRevision {
            revision = model.routeRevision
            map.removeOverlays(map.overlays)
            map.removeAnnotations(map.annotations.filter { !($0 is MKUserLocation) })
            if let route = model.route {
                map.addOverlay(route.polyline)
                if let destination = model.destination {
                    let pin = MKPointAnnotation()
                    pin.coordinate = destination.placemark.coordinate
                    pin.title = destination.name
                    map.addAnnotation(pin)
                }
                if !model.isGuiding {
                    map.setVisibleMapRect(route.polyline.boundingMapRect,
                        edgePadding: UIEdgeInsets(top: 90, left: 60, bottom: 140, right: 60), animated: false)
                }
            }
        }
        if followsPosition, let location = model.usableLocation, model.isGuiding || model.route == nil {
            let camera = MKMapCamera(lookingAtCenter: location.coordinate, fromDistance: 900,
                                     pitch: model.isGuiding ? 40 : 0,
                                     heading: location.course >= 0 ? location.course : map.camera.heading)
            map.setCamera(camera, animated: false)
        }
    }
    func zoom(_ multiplier: Double) {
        let camera = map.camera.copy() as! MKMapCamera
        camera.altitude = min(100_000, max(150, camera.altitude * multiplier))
        map.setCamera(camera, animated: !map.isHidden)
    }
    func pan(translation: CGPoint) {
        followsPosition = false
        let center = CGPoint(x: map.bounds.midX - translation.x, y: map.bounds.midY - translation.y)
        map.setCenter(map.convert(center, toCoordinateFrom: map), animated: false)
    }
    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
        let renderer = MKPolylineRenderer(polyline: line)
        renderer.strokeColor = .systemCyan
        renderer.lineWidth = 6
        return renderer
    }

    #if CARSTREAM_NAVIGATION_SCREENSHOTS && targetEnvironment(simulator)
    func mapViewWillStartRenderingMap(_ mapView: MKMapView) {
        mapView.accessibilityIdentifier = "navigation.map.loading"
    }
    func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
        mapView.accessibilityIdentifier = fullyRendered ? "navigation.map.ready" : "navigation.map.incomplete"
    }
    #endif
}

struct NavigationMap: UIViewControllerRepresentable {
    @ObservedObject var model: NavigationModel
    func makeUIViewController(context: Context) -> NavigationMapController { NavigationMapController(interactive: true) }
    func updateUIViewController(_ controller: NavigationMapController, context: Context) { controller.render(model) }
}
