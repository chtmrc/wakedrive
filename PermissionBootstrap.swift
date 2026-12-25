import Foundation
import CoreLocation
import CoreMotion
import HealthKit

@MainActor
final class PermissionBootstrap: NSObject, CLLocationManagerDelegate {
    static let shared = PermissionBootstrap()

    private let locationManager = CLLocationManager()
    private let motionManager = CMMotionActivityManager()
    private var didRequest = false

    private override init() {
        super.init()
        locationManager.delegate = self
    }

    func requestAllIfNeeded() async {
        guard !didRequest else { return }
        didRequest = true

        await HealthPermission.shared.request()
        requestMotionIfNeeded()
        requestLocationIfNeeded()
        WakeDriveSettings.didRequestPermissionsAtLaunch = true
    }

    private func requestMotionIfNeeded() {
        guard CMMotionActivityManager.isActivityAvailable() else { return }
        motionManager.queryActivityStarting(from: Date(), to: Date(), to: .main) { _, _ in }
    }

    private func requestLocationIfNeeded() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        default:
            break
        }
    }
}
