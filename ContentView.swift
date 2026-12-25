import SwiftUI

struct ContentView: View {
    @StateObject private var monitor = DrowsinessMonitor()
    @StateObject private var locator = RestAreaLocator()
    @StateObject private var recorder = DriveSessionRecorder.shared

    var body: some View {
        ZStack {
            if monitor.isAlertTriggered {
                alertScreen
            } else {
                dashboardScreen
            }
        }
        .onAppear {
            Task {
                await HealthPermission.shared.request()
            }
        }
        .onChange(of: monitor.isAlertTriggered) { _, triggered in
            guard triggered else { return }
            Task {
                await locator.searchNearestRestArea()
                if let restArea = locator.nearestRestArea {
                    monitor.updateAlertRestArea(name: restArea.name, distanceKm: restArea.distanceInKm)
                } else {
                    monitor.markRestAreaUnavailable(locator.statusMessage)
                }
            }
        }
    }

    private var dashboardScreen: some View {
        ScrollView {
            VStack(spacing: 10) {
                HStack {
                    Image(systemName: "steeringwheel")
                        .foregroundColor(monitor.isMonitoring ? .green : .gray)
                        .font(.title3)
                    Text("WakeDrive")
                        .font(.headline)
                        .fontWeight(.bold)
                }

                Text(monitor.statusMessage)
                    .font(.caption2)
                    .foregroundColor(monitor.isAttentionWarning ? .orange : .secondary)
                    .multilineTextAlignment(.center)

                HStack(spacing: 12) {
                    VStack {
                        Image(systemName: "heart.fill")
                            .foregroundColor(.red)
                        Text(monitor.currentHeartRate > 0 ? "\(Int(monitor.currentHeartRate))" : "--")
                            .font(.headline)
                        Text("BPM")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(6)
                    .background(Color.white.opacity(0.1))
                    .cornerRadius(8)

                    VStack {
                        Image(systemName: "gauge.with.needle.fill")
                            .foregroundColor(monitor.drowsinessScore > 40 ? .orange : .green)
                        Text("\(Int(monitor.drowsinessScore))%")
                            .font(.headline)
                        Text("Rischio")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(6)
                    .background(Color.white.opacity(0.1))
                    .cornerRadius(8)
                }

                Button(action: {
                    if monitor.isMonitoring {
                        monitor.stopMonitoring()
                    } else {
                        Task {
                            await monitor.startMonitoring()
                        }
                    }
                }) {
                    Label(
                        monitor.isMonitoring ? "Ferma Guida" : "Inizia Guida",
                        systemImage: monitor.isMonitoring ? "stop.fill" : "play.fill"
                    )
                    .font(.caption)
                    .fontWeight(.semibold)
                }
                .tint(monitor.isMonitoring ? .red : .green)
                .buttonStyle(.borderedProminent)

                if monitor.isMonitoring {
                    Button(action: {
                        monitor.markFeelingWell()
                    }) {
                        Label("Sto bene", systemImage: "hand.thumbsup.fill")
                            .font(.caption)
                            .fontWeight(.semibold)
                    }
                    .tint(.blue)
                    .buttonStyle(.borderedProminent)

                    Button(action: {
                        monitor.markTrafficLight()
                    }) {
                        Label("Semaforo", systemImage: "light.beacon.max.fill")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.bordered)

                    Text(recorder.isRecording ? "Acquisizione dati attiva · \(recorder.sampleCount)s" : "Registrazione in attesa")
                        .font(.system(size: 9))
                        .foregroundColor(.secondary)
                } else {
                    Button(action: {
                        monitor.simulateDrowsinessAlert()
                    }) {
                        Label("Prova demo allarme", systemImage: "bell.badge.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.yellow)
                    }
                    .buttonStyle(.bordered)
                }

                Text("Ausilio alla guida. Non è un dispositivo medico.")
                    .font(.system(size: 9))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 4)
        }
    }

    private var alertScreen: some View {
        Color.red.ignoresSafeArea()
            .overlay(
                ScrollView {
                    VStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 30))
                            .foregroundColor(.white)

                        Text("SVEGLIA!")
                            .font(.title3)
                            .fontWeight(.black)
                            .foregroundColor(.white)

                        Text("Calo di attenzione rilevato")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.9))

                        VStack(spacing: 2) {
                            Text("Prossima sosta")
                                .font(.system(size: 10))
                                .foregroundColor(.white.opacity(0.8))
                            Text(locator.nearestRestArea?.name ?? monitor.restAreaName)
                                .font(.system(size: 11, weight: .bold))
                                .multilineTextAlignment(.center)
                                .foregroundColor(.white)
                            if let distance = locator.nearestRestArea?.distanceInKm ?? monitor.restAreaDistanceKm {
                                Text(String(format: "a circa %.1f km", distance))
                                    .font(.system(size: 13, weight: .black))
                                    .foregroundColor(.yellow)
                            }
                        }
                        .padding(6)
                        .frame(maxWidth: .infinity)
                        .background(Color.black.opacity(0.45))
                        .cornerRadius(8)

                        if locator.nearestRestArea != nil {
                            Button(action: {
                                locator.openNavigationToRestArea()
                            }) {
                                Label("Vai all'Area Sosta", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                            }
                            .tint(.blue)
                            .buttonStyle(.borderedProminent)
                        }

                        Button("Sto Bene (Disattiva)") {
                            monitor.markFeelingWell()
                        }
                        .tint(.white.opacity(0.3))
                        .buttonStyle(.borderedProminent)
                        .font(.system(size: 11))
                    }
                    .padding(6)
                }
            )
    }
}
