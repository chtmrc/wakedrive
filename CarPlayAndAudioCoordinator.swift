import Foundation
#if os(iOS)
import AVFoundation
import HealthKit
#if canImport(CarPlay)
import CarPlay
#endif

@MainActor
final class CarPlayAndAudioCoordinator: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = CarPlayAndAudioCoordinator()

    private let healthStore = HKHealthStore()
    private let synthesizer = AVSpeechSynthesizer()
    @Published var isCarAudioConnected: Bool = false
    @Published var isCarPlayConnected: Bool = false

    override init() {
        super.init()
        synthesizer.delegate = self
        setupAudioSession()
        observeCarAudioConnections()
        setupWatchBridge()
    }

    private func setupAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            try session.setActive(true)
        } catch {
            print("Errore configurazione AVAudioSession: \(error.localizedDescription)")
        }
    }

    private func observeCarAudioConnections() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.checkCurrentRouteForCarAudio()
            }
        }
        checkCurrentRouteForCarAudio()
    }

    private func checkCurrentRouteForCarAudio() {
        let currentRoute = AVAudioSession.sharedInstance().currentRoute
        let hasCarAudio = currentRoute.outputs.contains { $0.portType == .carAudio }

        if hasCarAudio && !isCarAudioConnected {
            isCarAudioConnected = true
            isCarPlayConnected = true
            onCarPlayDidConnect()
        } else if !hasCarAudio && isCarAudioConnected {
            isCarAudioConnected = false
            isCarPlayConnected = false
            onCarPlayDidDisconnect()
        }
    }

    func onCarPlayDidConnect() {
        requestHealthAuthorizationIfNeeded()

        let config = HKWorkoutConfiguration()
        config.activityType = .other
        config.locationType = .outdoor

        healthStore.startWatchApp(with: config) { success, error in
            if success {
                print("Apple Watch avviato da CarPlay")
            } else if let error {
                print("Nota avvio Watch: \(error.localizedDescription)")
            }
        }

        WatchConnectivityManager.shared.sendCarPlayConnected()
        TripLogStore.shared.record("car", detail: "Audio auto / CarPlay collegato")
    }

    func onCarPlayDidDisconnect() {
        WatchConnectivityManager.shared.sendCarPlayDisconnected()
        stopLoudCarAlarm()
        TripLogStore.shared.record("car", detail: "Audio auto / CarPlay scollegato")
    }

    private func setupWatchBridge() {
        WatchConnectivityManager.shared.onDrowsinessAlertReceived = { [weak self] restArea, distance in
            Task { @MainActor in
                self?.triggerLoudCarAlarm(restArea: restArea, distance: distance)
            }
        }

        WatchConnectivityManager.shared.onAlertDismissed = { [weak self] in
            Task { @MainActor in
                self?.stopLoudCarAlarm()
            }
        }
    }

    func triggerLoudCarAlarm(restArea: String, distance: Double?) {
        setupAudioSession()

        let distanceText: String
        if let distance {
            distanceText = "Prossima area di servizio tra \(String(format: "%.1f", distance)) chilometri."
        } else {
            distanceText = "Fermati appena puoi in un luogo sicuro."
        }

        let utterance = AVSpeechUtterance(string: "Attenzione. Calo di attenzione rilevato. \(distanceText)")
        utterance.voice = AVSpeechSynthesisVoice(language: "it-IT")
        utterance.rate = 0.5
        utterance.volume = 1.0
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(utterance)
        TripLogStore.shared.record("alert", detail: "Allarme vocale: \(restArea)")
    }

    func stopLoudCarAlarm() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func requestHealthAuthorizationIfNeeded() {
        Task { @MainActor in
            await HealthPermission.shared.request()
        }
    }
}
#endif
