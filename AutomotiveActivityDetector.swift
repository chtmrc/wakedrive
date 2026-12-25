import Foundation
#if os(iOS)
import CoreMotion

/// Rilevatore automatico di guida via sensore di movimento (per auto con o senza CarPlay)
@MainActor
final class AutomotiveActivityDetector: ObservableObject {
    static let shared = AutomotiveActivityDetector()
    
    private let activityManager = CMMotionActivityManager()
    @Published var isDrivingDetected: Bool = false
    private var stopTimer: Timer?
    
    private init() {}
    
    /// Avvia l'ascolto passivo a bassissimo consumo energetico del coprocessore di movimento
    func startPassiveMonitoring() {
        guard CMMotionActivityManager.isActivityAvailable() else {
            print("CMMotionActivity non disponibile su questo dispositivo")
            return
        }
        
        activityManager.startActivityUpdates(to: .main) { [weak self] activity in
            guard let self = self, let activity = activity else { return }
            self.evaluateMotionActivity(activity)
        }
    }
    
    private func evaluateMotionActivity(_ activity: CMMotionActivity) {
        // Se l'iPhone rileva con certezza alta/media che siamo in automobile
        if activity.automotive && activity.confidence != .low {
            stopTimer?.invalidate()
            stopTimer = nil
            
            if !isDrivingDetected {
                isDrivingDetected = true
                print("🚗 [Zero-Click] Rilevata guida in automobile via CoreMotion! Attivo l'Apple Watch...")
                CarPlayAndAudioCoordinator.shared.onCarPlayDidConnect()
            }
        } else if !activity.automotive && isDrivingDetected {
            // Se l'utente scende dall'auto e inizia a camminare, attendiamo 2 minuti di conferma prima di spegnere
            if stopTimer == nil {
                stopTimer = Timer.scheduledTimer(withTimeInterval: 120.0, repeats: false) { [weak self] _ in
                    Task { @MainActor in
                        guard let self = self else { return }
                        self.isDrivingDetected = false
                        print("🚶 [Zero-Click] Conducente sceso dal veicolo. Disattivo l'Apple Watch per salvare batteria.")
                        CarPlayAndAudioCoordinator.shared.onCarPlayDidDisconnect()
                    }
                }
            }
        }
    }
    
    func stopPassiveMonitoring() {
        activityManager.stopActivityUpdates()
        stopTimer?.invalidate()
        stopTimer = nil
    }
}
#endif
