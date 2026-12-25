import AppIntents
import SwiftUI

/// Intent per avviare il monitoraggio (chiamabile da Siri e da "Automazioni" di iOS: es. 'Quando mi collego a CarPlay')
struct StartDrivingIntent: AppIntent {
    static let title: LocalizedStringResource = "Avvia Guida Protetta"
    static let description = IntentDescription("Avvia il rilevamento colpi di sonno con Apple Watch e CarPlay")
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: NSNotification.Name("StartWakeDriveMonitoring"), object: nil)
        return .result(dialog: "Guida protetta WakeDrive attivata. Buon viaggio!")
    }
}

/// Intent per fermare il monitoraggio (es. 'Quando mi disconnetto da CarPlay')
struct StopDrivingIntent: AppIntent {
    static let title: LocalizedStringResource = "Ferma Guida Protetta"
    static let description = IntentDescription("Ferma il rilevamento e disattiva i sensori di guida")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: NSNotification.Name("StopWakeDriveMonitoring"), object: nil)
        return .result(dialog: "Guida protetta disattivata.")
    }
}

/// Shortcuts provider per rendere i comandi subito visibili nell'app Comandi Rapidi di iPhone e Watch
struct WakeDriveShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartDrivingIntent(),
            phrases: [
                "Avvia \(.applicationName)",
                "Inizia guida con \(.applicationName)",
                "Attiva protezione sonno con \(.applicationName)"
            ],
            shortTitle: "Inizia Guida",
            systemImageName: "steeringwheel"
        )
        
        AppShortcut(
            intent: StopDrivingIntent(),
            phrases: [
                "Ferma \(.applicationName)",
                "Termina guida con \(.applicationName)"
            ],
            shortTitle: "Ferma Guida",
            systemImageName: "stop.fill"
        )
    }
}
