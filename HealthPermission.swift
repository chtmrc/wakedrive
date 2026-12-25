import Foundation
import HealthKit
import Combine

enum HealthPermissionStatus {
    case unavailable
    case notDetermined
    case denied
    case authorized
}

@MainActor
final class HealthPermission: ObservableObject {
    static let shared = HealthPermission()

    @Published var status: HealthPermissionStatus = .notDetermined
    @Published var message: String = "Autorizza Allenamenti e Battito"

    private let healthStore = HKHealthStore()

    private init() {
        refreshStatus()
    }

    var workoutType: HKWorkoutType { HKObjectType.workoutType() }

    var heartRateType: HKQuantityType? {
        HKObjectType.quantityType(forIdentifier: .heartRate)
    }

    func refreshStatus() {
        guard HKHealthStore.isHealthDataAvailable() else {
            status = .unavailable
            message = "Dati Salute non disponibili su questo dispositivo"
            return
        }

        switch healthStore.authorizationStatus(for: workoutType) {
        case .sharingAuthorized:
            status = .authorized
            message = "Allenamenti e battito autorizzati"
        case .sharingDenied:
            status = .denied
            message = "Permesso negato. Attivalo da Impostazioni > Privacy > Salute > WakeDrive"
        case .notDetermined:
            status = .notDetermined
            message = "Tocca Autorizza e consenti Allenamenti e Frequenza cardiaca"
        @unknown default:
            status = .notDetermined
            message = "Autorizza Allenamenti e Battito"
        }
    }

    @discardableResult
    func request() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else {
            refreshStatus()
            return false
        }

        var readTypes: Set<HKObjectType> = [workoutType]
        if let heartRateType {
            readTypes.insert(heartRateType)
        }

        do {
            try await healthStore.requestAuthorization(toShare: [workoutType], read: readTypes)
        } catch {
            message = "Richiesta Salute non riuscita: \(error.localizedDescription)"
            refreshStatus()
            return false
        }

        refreshStatus()
        return status == .authorized
    }
}
