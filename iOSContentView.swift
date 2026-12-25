import SwiftUI
import MapKit
import UIKit

#if os(iOS)
struct iOSContentView: View {
    @StateObject private var coordinator = CarPlayAndAudioCoordinator.shared
    @StateObject private var connectivity = WatchConnectivityManager.shared
    @StateObject private var tripLog = TripLogStore.shared
    @StateObject private var healthPermission = HealthPermission.shared
    @StateObject private var sessions = DriveSessionArchive.shared
    @State private var watchStatus: String = "In ascolto dell'Apple Watch..."
    @State private var currentHeartRate: Double = 0
    @State private var drowsinessScore: Double = 0
    @State private var isWatchMonitoring: Bool = false
    @State private var lastAlertLocation: String?
    @State private var lastAlertDistance: Double?
    @State private var serviceMode = WakeDriveSettings.isServiceModeEnabled
    @State private var privacyAccepted = UserDefaults.standard.bool(forKey: WakeDriveSettings.privacyAcceptedKey)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    headerCard
                    privacyCard
                    healthPermissionCard
                    carPlayStatusCard
                    watchDataCard
                    acquisitionCard
                    serviceModeCard
                    tripLogCard
                    testAlarmCard
                    automaticProtectionCard
                }
                .padding()
            }
            .navigationTitle("WakeDrive")
            .background(Color(uiColor: .systemGroupedBackground))
            .onAppear {
                setupConnectivityCallbacks()
                healthPermission.refreshStatus()
                Task {
                    await healthPermission.request()
                }
            }
        }
    }

    private var headerCard: some View {
        HStack(spacing: 16) {
            Image(systemName: "steeringwheel")
                .font(.system(size: 40))
                .foregroundColor(.blue)

            VStack(alignment: .leading, spacing: 4) {
                Text("WakeDrive")
                    .font(.title2)
                    .fontWeight(.bold)
                Text("Ausilio alla guida e alla vigilanza")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private var privacyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Privacy e limiti")
                .font(.headline)
            Text("WakeDrive usa battito, movimento e posizione solo per avvisarti durante la guida. In acquisizione registra anche la sessione sul dispositivo, per tarare l'app. Non è un dispositivo medico e non sostituisce la sosta.")
                .font(.caption)
                .foregroundColor(.secondary)
            if !privacyAccepted {
                Button("Ho letto e accetto") {
                    privacyAccepted = true
                    UserDefaults.standard.set(true, forKey: WakeDriveSettings.privacyAcceptedKey)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private var healthPermissionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: healthPermission.status == .authorized ? "checkmark.heart.fill" : "heart.text.clipboard")
                    .foregroundColor(healthPermission.status == .authorized ? .green : .orange)
                Text("Permesso Allenamenti")
                    .font(.headline)
                Spacer()
                Text(healthPermission.status == .authorized ? "OK" : "DA AUTORIZZARE")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundColor(healthPermission.status == .authorized ? .green : .orange)
            }

            Text(healthPermission.message)
                .font(.caption)
                .foregroundColor(.secondary)

            if healthPermission.status != .authorized {
                Button("Autorizza Allenamenti e Battito") {
                    Task {
                        await healthPermission.request()
                    }
                }
                .buttonStyle(.borderedProminent)

                if healthPermission.status == .denied {
                    Button("Apri Impostazioni Salute") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private var carPlayStatusCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "car.fill")
                    .foregroundColor(coordinator.isCarAudioConnected ? .green : .orange)
                Text("Audio auto / CarPlay")
                    .font(.headline)
                Spacer()
                Text(coordinator.isCarAudioConnected ? "COLLEGATO" : "NON COLLEGATO")
                    .font(.caption)
                    .fontWeight(.bold)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background((coordinator.isCarAudioConnected ? Color.green : Color.orange).opacity(0.15))
                    .foregroundColor(coordinator.isCarAudioConnected ? .green : .orange)
                    .cornerRadius(6)
            }

            Text(coordinator.isCarAudioConnected ?
                 "L'allarme vocale può uscire dalle casse dell'auto." :
                 "Le cuffie Bluetooth non avviano più il monitoraggio. Serve l'audio dell'auto, CarPlay, oppure il rilevamento di guida.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private var watchDataCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "applewatch")
                    .foregroundColor(.blue)
                Text("Apple Watch al polso")
                    .font(.headline)
                Spacer()
                Text(isWatchMonitoring ? "ATTIVO" : "IN ATTESA")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundColor(isWatchMonitoring ? .green : .secondary)
            }

            Text(watchStatus)
                .font(.caption)
                .foregroundColor(.secondary)

            HStack(spacing: 12) {
                VStack {
                    Image(systemName: "heart.fill")
                        .foregroundColor(.red)
                    Text(currentHeartRate > 0 ? "\(Int(currentHeartRate))" : "--")
                        .font(.title2)
                        .fontWeight(.bold)
                    Text("BPM")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color(uiColor: .tertiarySystemGroupedBackground))
                .cornerRadius(8)

                VStack {
                    Image(systemName: "gauge.with.needle.fill")
                        .foregroundColor(drowsinessScore > 40 ? .orange : .green)
                    Text("\(Int(drowsinessScore))%")
                        .font(.title2)
                        .fontWeight(.bold)
                    Text("Indice attenzione")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color(uiColor: .tertiarySystemGroupedBackground))
                .cornerRadius(8)
            }

            if let restArea = lastAlertLocation {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ultima segnalazione:")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    if let dist = lastAlertDistance {
                        Text("\(restArea) (a circa \(String(format: "%.1f", dist)) km)")
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundColor(.red)
                    } else {
                        Text(restArea)
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundColor(.red)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.1))
                .cornerRadius(6)
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private var serviceModeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Modalità servizio", isOn: $serviceMode)
                .onChange(of: serviceMode) { _, enabled in
                    WakeDriveSettings.isServiceModeEnabled = enabled
                    connectivity.sendServiceMode(enabled)
                    tripLog.record("settings", detail: enabled ? "Modalità servizio attiva" : "Modalità servizio disattiva")
                }
            Text("Nei turni notturni abbassa leggermente la soglia di attenzione. Resta un ausilio, non un obbligo operativo.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private var acquisitionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "waveform.path.ecg")
                    .foregroundColor(.blue)
                Text("Acquisizione dati")
                    .font(.headline)
                Spacer()
                Text(isWatchMonitoring ? "IN CORSO" : "IN ATTESA")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundColor(isWatchMonitoring ? .green : .secondary)
            }

            Text("Durante la guida in servizio l'orologio registra battito, movimento e GPS. Tocca Sto bene se sei vigile, e Semaforo quando sei fermo al rosso.")
                .font(.caption)
                .foregroundColor(.secondary)

            if let last = sessions.summaries.first {
                VStack(alignment: .leading, spacing: 4) {
                    Text(last.startedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .fontWeight(.semibold)
                    Text("Durata \(Int(last.durationSeconds / 60)) min · \(last.sampleCount) campioni")
                        .font(.caption)
                    Text("Sto bene \(last.stoBeneCount) · Falsi allarmi \(last.falseAlarmCount) · Semafori \(last.trafficLightCount)")
                        .font(.caption)
                    Text("Allarmi \(last.alertCount) · da fermo \(last.alertsWhileStopped) · in marcia \(last.alertsWhileMoving)")
                        .font(.caption)
                    Text(String(format: "Battito medio %.0f · velocità media %.0f km/h", last.averageHeartRate, last.averageSpeedKmh))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                ShareLink(item: sessions.csvURL(for: last)) {
                    Label("Condividi dati sessione", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Text("Nessuna sessione ancora. Dopo la guida i dati arrivano qui dall'Apple Watch.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private var tripLogCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Registro viaggio")
                    .font(.headline)
                Spacer()
                if !tripLog.entries.isEmpty {
                    Button("Svuota") { tripLog.clear() }
                        .font(.caption)
                }
            }

            if tripLog.entries.isEmpty {
                Text("Nessun evento registrato.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else {
                ForEach(tripLog.entries.prefix(6)) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.detail)
                            .font(.caption)
                        Text(entry.date.formatted(date: .omitted, time: .shortened))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private var testAlarmCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Prova demo allarme vocale")
                .font(.headline)
            Text("Da usare a veicolo fermo. Non avviare questa prova mentre guidi.")
                .font(.caption)
                .foregroundColor(.secondary)

            Button(action: {
                coordinator.triggerLoudCarAlarm(restArea: "Prova demo", distance: nil)
            }) {
                Label("Prova voce di allarme", systemImage: "speaker.wave.3.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private var automaticProtectionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundColor(.green)
                    .font(.title3)
                Text("Protezione automatica")
                    .font(.headline)
            }

            Text("WakeDrive può attivarsi quando rileva la guida o l'audio dell'auto. Quando scendi dal veicolo, il monitoraggio si ferma per risparmiare batteria.")
                .font(.caption)
                .foregroundColor(.secondary)
                .lineSpacing(2)
        }
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private func setupConnectivityCallbacks() {
        AutomotiveActivityDetector.shared.startPassiveMonitoring()
        connectivity.sendServiceMode(serviceMode)

        connectivity.onTelemetryReceived = { heartRate, score, status, monitoring in
            Task { @MainActor in
                self.currentHeartRate = heartRate
                self.drowsinessScore = score
                self.watchStatus = status
                self.isWatchMonitoring = monitoring
            }
        }

        connectivity.onDrowsinessAlertReceived = { restArea, dist in
            Task { @MainActor in
                self.lastAlertLocation = restArea
                self.lastAlertDistance = dist
                self.drowsinessScore = max(self.drowsinessScore, 70)
                self.tripLog.record("alert", detail: restArea)
                coordinator.triggerLoudCarAlarm(restArea: restArea, distance: dist)
            }
        }

        connectivity.onAlertDismissed = {
            Task { @MainActor in
                coordinator.stopLoudCarAlarm()
            }
        }

        connectivity.onFeelingWellReceived = {
            Task { @MainActor in
                self.tripLog.record("sto_bene", detail: "Segnale di vigilanza dall'Apple Watch")
            }
        }

        connectivity.onDriveSessionReceived = { url in
            Task { @MainActor in
                DriveSessionArchive.shared.importSession(from: url)
            }
        }
    }
}
#endif
