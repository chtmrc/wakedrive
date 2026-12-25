import Foundation
import WatchConnectivity

@MainActor
final class WatchConnectivityManager: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchConnectivityManager()

    var onStartMonitoringRequested: (@Sendable () -> Void)?
    var onStopMonitoringRequested: (@Sendable () -> Void)?
    var onDrowsinessAlertReceived: (@Sendable (_ restAreaName: String, _ distanceKm: Double?) -> Void)?
    var onTelemetryReceived: (@Sendable (_ heartRate: Double, _ score: Double, _ status: String, _ isMonitoring: Bool) -> Void)?
    var onServiceModeChanged: (@Sendable (_ enabled: Bool) -> Void)?
    var onAlertDismissed: (@Sendable () -> Void)?
    var onFeelingWellReceived: (@Sendable () -> Void)?
    var onDriveSessionReceived: (@Sendable (_ fileURL: URL) -> Void)?

    override init() {
        super.init()
        if WCSession.isSupported() {
            let session = WCSession.default
            session.delegate = self
            session.activate()
        }
    }

    func notifyDrowsinessDetected(restAreaName: String, distanceKm: Double?) {
        var payload: [String: Any] = [
            "EVENT": "DROWSINESS_ALERT",
            "REST_AREA": restAreaName,
            "TIMESTAMP": Date().timeIntervalSince1970
        ]
        if let distanceKm {
            payload["DISTANCE"] = distanceKm
        }
        send(payload)
    }

    func notifyAlertDismissed() {
        send(["EVENT": "ALERT_DISMISSED"])
    }

    func sendTelemetry(heartRate: Double, score: Double, status: String, isMonitoring: Bool) {
        send([
            "EVENT": "TELEMETRY",
            "HEART_RATE": heartRate,
            "SCORE": score,
            "STATUS": status,
            "MONITORING": isMonitoring
        ])
    }

    func sendCarPlayConnected() {
        send(["COMMAND": "START_DRIVING"])
    }

    func sendCarPlayDisconnected() {
        send(["COMMAND": "STOP_DRIVING"])
    }

    func sendServiceMode(_ enabled: Bool) {
        send(["COMMAND": enabled ? "SERVICE_MODE_ON" : "SERVICE_MODE_OFF"])
    }

    func sendAcquisitionEvent(kind: String, event: DriveEvent) {
        var payload: [String: Any] = [
            "EVENT": "ACQUISITION_EVENT",
            "KIND": kind,
            "TIMESTAMP": event.t,
            "HEART_RATE": event.hr,
            "MOTION": event.motion,
            "STILL": event.still,
            "SCORE": event.score,
            "ALERT": event.alert
        ]
        if let speed = event.speedKmh {
            payload["SPEED"] = speed
        }
        send(payload)
    }

    func transferDriveSession(at url: URL) {
        guard WCSession.default.activationState == .activated else { return }
        WCSession.default.transferFile(url, metadata: [
            "EVENT": "DRIVE_SESSION",
            "FILE": url.lastPathComponent
        ])
    }

    private func send(_ payload: [String: Any]) {
        guard WCSession.default.activationState == .activated else { return }

        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil) { _ in
                try? WCSession.default.updateApplicationContext(payload)
            }
        } else {
            try? WCSession.default.updateApplicationContext(payload)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        Task { @MainActor in
            self.processReceived(message)
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in
            self.processReceived(applicationContext)
        }
    }

    private func processReceived(_ message: [String: Any]) {
        if let command = message["COMMAND"] as? String {
            switch command {
            case "START_DRIVING":
                onStartMonitoringRequested?()
            case "STOP_DRIVING":
                onStopMonitoringRequested?()
            case "SERVICE_MODE_ON":
                onServiceModeChanged?(true)
            case "SERVICE_MODE_OFF":
                onServiceModeChanged?(false)
            default:
                break
            }
        }

        guard let event = message["EVENT"] as? String else { return }

        switch event {
        case "DROWSINESS_ALERT":
            let name = message["REST_AREA"] as? String ?? "Sosta da verificare"
            let distance = message["DISTANCE"] as? Double
            onDrowsinessAlertReceived?(name, distance)
        case "ALERT_DISMISSED":
            onAlertDismissed?()
        case "TELEMETRY":
            let heartRate = message["HEART_RATE"] as? Double ?? 0
            let score = message["SCORE"] as? Double ?? 0
            let status = message["STATUS"] as? String ?? ""
            let monitoring = message["MONITORING"] as? Bool ?? false
            onTelemetryReceived?(heartRate, score, status, monitoring)
        case "ACQUISITION_EVENT":
            let kind = message["KIND"] as? String ?? ""
            if kind == "sto_bene" || kind == "falso_allarme" || kind == "semaforo" {
                onFeelingWellReceived?()
            }
        default:
            break
        }
    }

    nonisolated func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let destination = DriveSessionFiles.directory.appendingPathComponent(file.fileURL.lastPathComponent)
        try? FileManager.default.removeItem(at: destination)
        do {
            try FileManager.default.copyItem(at: file.fileURL, to: destination)
            Task { @MainActor in
                self.onDriveSessionReceived?(destination)
            }
        } catch {
            print("Trasferimento sessione non riuscito: \(error.localizedDescription)")
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        print("WCSession attivata con stato: \(activationState.rawValue)")
    }

    #if os(iOS)
    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }
    #endif
}
