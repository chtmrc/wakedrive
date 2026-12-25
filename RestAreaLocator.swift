import Foundation
import CoreLocation
import MapKit

struct RestAreaItem: Identifiable {
    let id = UUID()
    let name: String
    let distanceInKm: Double
    let mapItem: MKMapItem
}

@MainActor
final class RestAreaLocator: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let locationManager = CLLocationManager()
    @Published var nearestRestArea: RestAreaItem?
    @Published var isSearching: Bool = false
    @Published var statusMessage: String = "In attesa della posizione"
    private var currentLocation: CLLocation?

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in
            self.currentLocation = last
            if self.statusMessage == "In attesa della posizione" {
                self.statusMessage = "Posizione disponibile"
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch manager.authorizationStatus {
            case .denied, .restricted:
                self.statusMessage = "Posizione non autorizzata"
                self.nearestRestArea = nil
            case .authorizedAlways, .authorizedWhenInUse:
                manager.startUpdatingLocation()
            default:
                break
            }
        }
    }

    func searchNearestRestArea() async {
        isSearching = true
        defer { isSearching = false }

        nearestRestArea = nil

        guard let userLoc = currentLocation else {
            statusMessage = "Posizione non disponibile"
            return
        }

        let queries = ["Area di Servizio", "Area di Sosta", "Autogrill", "Stazione di servizio"]
        var candidates: [MKMapItem] = []

        for query in queries {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = query
            request.region = MKCoordinateRegion(
                center: userLoc.coordinate,
                latitudinalMeters: 25000,
                longitudinalMeters: 25000
            )

            do {
                let response = try await MKLocalSearch(request: request).start()
                candidates.append(contentsOf: response.mapItems)
            } catch {
                continue
            }
        }

        let ranked = candidates.compactMap { item -> RestAreaItem? in
            let itemLocation = CLLocation(
                latitude: item.placemark.coordinate.latitude,
                longitude: item.placemark.coordinate.longitude
            )
            let distanceKm = userLoc.distance(from: itemLocation) / 1000.0
            guard distanceKm <= 25 else { return nil }
            return RestAreaItem(
                name: item.name ?? "Area di sosta",
                distanceInKm: distanceKm,
                mapItem: item
            )
        }
        .sorted { $0.distanceInKm < $1.distanceInKm }

        if let best = ranked.first {
            nearestRestArea = best
            statusMessage = "Sosta trovata"
        } else {
            statusMessage = "Nessuna area di sosta trovata nelle vicinanze"
        }
    }

    func openNavigationToRestArea() {
        guard let mapItem = nearestRestArea?.mapItem else { return }
        mapItem.openInMaps(launchOptions: [
            MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving
        ])
    }
}
