import Foundation
import CoreMotion
import HealthKit
import WatchKit

@MainActor
final class DrowsinessMonitor: NSObject, ObservableObject, HKLiveWorkoutBuilderDelegate, HKWorkoutSessionDelegate {
    private let motionManager = CMMotionManager()
    private let healthStore = HKHealthStore()
    private var workoutSession: HKWorkoutSession?
    private var workoutBuilder: HKLiveWorkoutBuilder?
    private var workoutDataSource: HKLiveWorkoutDataSource?

    @Published var isMonitoring: Bool = false
    @Published var isCalibrating: Bool = false
    @Published var calibrationProgress: Double = 0
    @Published var drowsinessScore: Double = 0
    @Published var isAlertTriggered: Bool = false
    @Published var isAttentionWarning: Bool = false
    @Published var currentHeartRate: Double = 0
    @Published var statusMessage: String = "In attesa"
    @Published var restAreaName: String = "Ricerca sosta in corso"
    @Published var restAreaDistanceKm: Double?
    @Published var stillSeconds: Double = 0
    @Published var lastMotionEnergy: Double = 0
    @Published var lastMotionPeak: Double = 0

    private var stillSecondsCount: Double = 0
    private var motionWindow: [Double] = []
    private var lastHeadNodAt: Date?
    private var gravityHistory: [CMAcceleration] = []
    private var wheelGravity: CMAcceleration?
    private var dropCandidateAt: Date?
    private var dropCandidateGravity: CMAcceleration?
    private var dropHoldSeconds: Double = 0
    private var lastArmDropAt: Date?
    private var lastArmDropHaptic: Date?
    private var stillAfterDrop: Double = 0
    private var baselineHeartRate: Double?
    private var calibrationHeartRates: [Double] = []
    private var calibrationStartedAt: Date?
    private var lastHeartRateContribution: Date?
    private var lastAttentionHaptic: Date?
    private var lastTelemetrySent: Date?
    private var hapticTask: Task<Void, Never>?
    private var calibrationTask: Task<Void, Never>?
    private var heartRateWatchTask: Task<Void, Never>?
    private var heartRateQuery: HKQuery?
    private let sampleInterval: Double = 0.05

    override init() {
        super.init()
        setupCarPlayAndIntentListeners()
    }

    private var attentionThreshold: Double {
        WakeDriveSettings.isServiceModeEnabled && WakeDriveSettings.isNightHours ? 40 : 45
    }

    private var alertThreshold: Double {
        WakeDriveSettings.isServiceModeEnabled && WakeDriveSettings.isNightHours ? 65 : 70
    }

    private func setupCarPlayAndIntentListeners() {
        WatchConnectivityManager.shared.onStartMonitoringRequested = { [weak self] in
            Task { @MainActor in
                await self?.startMonitoring()
                self?.statusMessage = "Avviato da auto / CarPlay"
            }
        }

        WatchConnectivityManager.shared.onStopMonitoringRequested = { [weak self] in
            Task { @MainActor in
                self?.stopMonitoring()
                self?.statusMessage = "Fermato: veicolo disconnesso"
            }
        }

        WatchConnectivityManager.shared.onServiceModeChanged = { enabled in
            Task { @MainActor in
                WakeDriveSettings.isServiceModeEnabled = enabled
            }
        }

        NotificationCenter.default.addObserver(forName: NSNotification.Name("StartWakeDriveMonitoring"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                await self?.startMonitoring()
            }
        }

        NotificationCenter.default.addObserver(forName: NSNotification.Name("StopWakeDriveMonitoring"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.stopMonitoring()
            }
        }
    }

    func startMonitoring() async {
        guard !isMonitoring else { return }

        statusMessage = "Autorizza Allenamenti sull'iPhone"
        let authorized = await HealthPermission.shared.request()
        guard authorized else {
            statusMessage = HealthPermission.shared.status == .denied
                ? "Apri iPhone: Impostazioni > Privacy > Salute > WakeDrive"
                : "Guarda l'iPhone e consenti Allenamenti e Battito"
            return
        }

        do {
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .other
            configuration.locationType = .outdoor

            workoutSession = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
            workoutSession?.delegate = self
            workoutBuilder = workoutSession?.associatedWorkoutBuilder()
            let dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: configuration)
            if let heartRateType = HKObjectType.quantityType(forIdentifier: .heartRate) {
                dataSource.enableCollection(for: heartRateType, predicate: nil)
            }
            workoutDataSource = dataSource
            workoutBuilder?.dataSource = dataSource
            workoutBuilder?.delegate = self

            workoutSession?.startActivity(with: Date())
            try await workoutBuilder?.beginCollection(at: Date())

            isMonitoring = true
            prepareBaseline()
            TripLogStore.shared.record("start", detail: "Monitoraggio avviato")
        } catch {
            statusMessage = "Allenamento non avviato. Autorizza Salute sull'iPhone e riprova"
            return
        }

        startMotionUpdates()
        startHeartRateQuery()
        DriveLocationTracker.shared.start()
        DriveSessionRecorder.shared.start { [weak self] in
            DriveSessionRecorder.DriveSnapshot(
                hr: self?.currentHeartRate ?? 0,
                motion: self?.lastMotionEnergy ?? 0,
                motionPeak: self?.lastMotionPeak ?? 0,
                still: self?.stillSeconds ?? 0,
                score: self?.drowsinessScore ?? 0,
                alert: self?.isAlertTriggered ?? false,
                attention: self?.isAttentionWarning ?? false
            )
        }
    }

    private func prepareBaseline() {
        calibrationHeartRates = []
        calibrationStartedAt = Date()
        drowsinessScore = 0
        stillSecondsCount = 0
        stillSeconds = 0
        lastHeadNodAt = nil
        lastArmDropAt = nil
        stillAfterDrop = 0
        dropCandidateAt = nil
        dropCandidateGravity = nil
        dropHoldSeconds = 0
        wheelGravity = nil
        gravityHistory.removeAll()
        motionWindow.removeAll()
        isAttentionWarning = false
        calibrationProgress = 0

        if let saved = WakeDriveSettings.savedBaselineHeartRate {
            baselineHeartRate = saved
            isCalibrating = false
            statusMessage = "Monitoraggio attivo"
        } else {
            baselineHeartRate = currentHeartRate > 0 ? currentHeartRate : nil
            isCalibrating = false
            statusMessage = "Monitoraggio attivo"
        }

        calibrationTask?.cancel()
        calibrationTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            await MainActor.run {
                self?.finishBackgroundBaselineUpdate()
            }
        }
    }

    private func finishBackgroundBaselineUpdate() {
        if !calibrationHeartRates.isEmpty {
            let average = calibrationHeartRates.reduce(0, +) / Double(calibrationHeartRates.count)
            baselineHeartRate = average
            WakeDriveSettings.savedBaselineHeartRate = average
        } else if currentHeartRate > 0 {
            baselineHeartRate = currentHeartRate
            WakeDriveSettings.savedBaselineHeartRate = currentHeartRate
        }
        if isMonitoring && !isAlertTriggered {
            statusMessage = "Monitoraggio attivo"
        }
    }

    private func startHeartRateWatchdog() {
        heartRateWatchTask?.cancel()
        heartRateWatchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            await MainActor.run {
                guard let self, self.isMonitoring, self.currentHeartRate <= 0 else { return }
                self.statusMessage = "Battito non letto: tieni l'orologio aderente"
            }
        }
    }

    private func startMotionUpdates() {
        guard motionManager.isDeviceMotionAvailable else {
            statusMessage = "Giroscopio non disponibile"
            return
        }

        motionManager.deviceMotionUpdateInterval = sampleInterval
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            self.analyzeMotion(motion: motion)
        }
    }

    private func analyzeMotion(motion: CMDeviceMotion) {
        guard isMonitoring, !isAlertTriggered else { return }

        let rotationRate = motion.rotationRate
        let angularMagnitude = sqrt(pow(rotationRate.x, 2) + pow(rotationRate.y, 2) + pow(rotationRate.z, 2))
        let acceleration = motion.userAcceleration
        let accelerationMagnitude = sqrt(pow(acceleration.x, 2) + pow(acceleration.y, 2) + pow(acceleration.z, 2))
        let instantEnergy = angularMagnitude + (accelerationMagnitude * 1.8)

        motionWindow.append(instantEnergy)
        if motionWindow.count > 30 {
            motionWindow.removeFirst()
        }
        let windowEnergy = motionWindow.reduce(0, +) / Double(motionWindow.count)
        lastMotionEnergy = windowEnergy
        lastMotionPeak = max(instantEnergy, lastMotionPeak * 0.82)

        detectArmDrop(motion: motion, accelerationMagnitude: accelerationMagnitude)

        if windowEnergy < 0.18 {
            stillSecondsCount += sampleInterval
        } else if angularMagnitude > 2.8 && stillSecondsCount > 6.0 {
            lastHeadNodAt = Date()
            stillSecondsCount = max(0, stillSecondsCount - sampleInterval * 2)
        } else {
            stillSecondsCount = max(0, stillSecondsCount - sampleInterval)
        }

        stillSeconds = stillSecondsCount

        if recentArmDrop {
            if windowEnergy < 0.22 {
                stillAfterDrop += sampleInterval
            } else if windowEnergy > 0.55 {
                stillAfterDrop = 0
            }
        } else {
            stillAfterDrop = 0
        }

        updateRiskScore()
        evaluateAlertState()
        sendTelemetryIfNeeded()
    }

    private var recentArmDrop: Bool {
        guard let lastArmDropAt else { return false }
        return Date().timeIntervalSince(lastArmDropAt) < 8
    }

    private func detectArmDrop(motion: CMDeviceMotion, accelerationMagnitude: Double) {
        let current = motion.gravity
        gravityHistory.append(current)
        if gravityHistory.count > 20 {
            gravityHistory.removeFirst()
        }

        if wheelGravity == nil, gravityHistory.count >= 12, accelerationMagnitude < 0.28 {
            wheelGravity = averageGravity(gravityHistory)
        }

        guard let wheelGravity else { return }

        let deltaFromWheel = gravityDistance(current, wheelGravity)
        let now = Date()

        if dropCandidateAt == nil {
            if deltaFromWheel > 0.72 && accelerationMagnitude > 0.42 {
                dropCandidateAt = now
                dropCandidateGravity = current
                dropHoldSeconds = 0
            } else if deltaFromWheel < 0.28 && accelerationMagnitude < 0.25 {
                self.wheelGravity = blendGravity(wheelGravity, current, factor: 0.04)
            }
            return
        }

        if deltaFromWheel < 0.38 {
            clearDropCandidate()
            return
        }

        if let dropCandidateAt, now.timeIntervalSince(dropCandidateAt) > 6 {
            clearDropCandidate()
            return
        }

        if let dropCandidateGravity,
           gravityDistance(current, dropCandidateGravity) < 0.32,
           accelerationMagnitude < 0.24 {
            dropHoldSeconds += sampleInterval
        } else {
            dropHoldSeconds = max(0, dropHoldSeconds - sampleInterval)
            if let dropCandidateGravity, gravityDistance(current, dropCandidateGravity) >= 0.32 {
                self.dropCandidateGravity = current
            }
        }

        guard dropHoldSeconds >= 2.5, deltaFromWheel > 0.68 else { return }
        if let lastArmDropAt, now.timeIntervalSince(lastArmDropAt) < 8 {
            clearDropCandidate()
            return
        }

        lastArmDropAt = now
        stillAfterDrop = 0
        drowsinessScore = max(drowsinessScore, 62)
        isAttentionWarning = true
        statusMessage = "Braccio sceso dal volante"
        DriveSessionRecorder.shared.recordEvent("caduta_braccio")
        TripLogStore.shared.record("caduta_braccio", detail: "Caduta del braccio confermata")
        playArmDropWarning()
        clearDropCandidate()
    }

    private func clearDropCandidate() {
        dropCandidateAt = nil
        dropCandidateGravity = nil
        dropHoldSeconds = 0
    }

    private func gravityDistance(_ a: CMAcceleration, _ b: CMAcceleration) -> Double {
        sqrt(pow(a.x - b.x, 2) + pow(a.y - b.y, 2) + pow(a.z - b.z, 2))
    }

    private func averageGravity(_ values: [CMAcceleration]) -> CMAcceleration {
        let count = Double(values.count)
        return CMAcceleration(
            x: values.reduce(0) { $0 + $1.x } / count,
            y: values.reduce(0) { $0 + $1.y } / count,
            z: values.reduce(0) { $0 + $1.z } / count
        )
    }

    private func blendGravity(_ current: CMAcceleration, _ sample: CMAcceleration, factor: Double) -> CMAcceleration {
        CMAcceleration(
            x: current.x + (sample.x - current.x) * factor,
            y: current.y + (sample.y - current.y) * factor,
            z: current.z + (sample.z - current.z) * factor
        )
    }

    private func playArmDropWarning() {
        let now = Date()
        if let lastArmDropHaptic, now.timeIntervalSince(lastArmDropHaptic) < 3 {
            return
        }
        lastArmDropHaptic = now
        WKInterfaceDevice.current().play(.failure)
        Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            WKInterfaceDevice.current().play(.retry)
            try? await Task.sleep(nanoseconds: 180_000_000)
            WKInterfaceDevice.current().play(.failure)
        }
    }

    private var isVehicleStopped: Bool {
        guard let speed = DriveLocationTracker.shared.recentSpeedKmh else { return false }
        return speed < 5
    }

    private var heartRateDropped: Bool {
        guard let baselineHeartRate, currentHeartRate > 30 else { return false }
        return currentHeartRate <= baselineHeartRate - 8 && currentHeartRate < baselineHeartRate * 0.88
    }

    private var recentHeadNod: Bool {
        guard let lastHeadNodAt else { return false }
        return Date().timeIntervalSince(lastHeadNodAt) < 4
    }

    private var supportingSleepSign: Bool {
        heartRateDropped || recentHeadNod || recentArmDrop
    }

    private var attentionStillnessLimit: Double {
        if isVehicleStopped {
            return supportingSleepSign ? 22 : 28
        }
        return supportingSleepSign ? 18 : 24
    }

    private var alertStillnessLimit: Double {
        if supportingSleepSign {
            return isVehicleStopped ? 32 : 28
        }
        return isVehicleStopped ? 42 : 38
    }

    private func updateRiskScore() {
        let alertLimit = max(alertStillnessLimit, 1)
        if stillSecondsCount <= 5 {
            drowsinessScore = max(0, drowsinessScore - 0.35)
            return
        }

        let progress = min(1, stillSecondsCount / alertLimit)
        var score = progress * alertThreshold
        if heartRateDropped {
            score = min(100, score + 8)
        }
        if recentHeadNod && stillSecondsCount >= attentionStillnessLimit {
            score = min(100, score + 6)
        }
        if recentArmDrop {
            score = max(score, 62)
        }
        drowsinessScore = max(drowsinessScore * 0.15 + score * 0.85, score)
    }

    private func startHeartRateQuery() {
        guard let sampleType = HKObjectType.quantityType(forIdentifier: .heartRate) else { return }

        if let heartRateQuery {
            healthStore.stop(heartRateQuery)
        }

        fetchLatestHeartRate()

        let predicate = HKQuery.predicateForSamples(
            withStart: Date().addingTimeInterval(-120),
            end: nil,
            options: .strictStartDate
        )
        let query = HKAnchoredObjectQuery(
            type: sampleType,
            predicate: predicate,
            anchor: nil,
            limit: HKObjectQueryNoLimit
        ) { [weak self] _, samples, _, _, _ in
            self?.handleHeartRateSamples(samples)
        }
        query.updateHandler = { [weak self] _, samples, _, _, _ in
            self?.handleHeartRateSamples(samples)
        }
        healthStore.execute(query)
        heartRateQuery = query

        heartRateWatchTask?.cancel()
        heartRateWatchTask = Task { [weak self] in
            var waited: Double = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                waited += 1
                await MainActor.run {
                    guard let self, self.isMonitoring else { return }
                    self.readHeartRateFromWorkout()
                    self.fetchLatestHeartRate()
                    if self.currentHeartRate <= 0 && waited >= 12 {
                        self.statusMessage = "Battito non letto: tieni l'orologio aderente"
                    }
                }
            }
        }
    }

    private func readHeartRateFromWorkout() {
        guard let heartRateType = HKObjectType.quantityType(forIdentifier: .heartRate),
              let quantity = workoutBuilder?.statistics(for: heartRateType)?.mostRecentQuantity() else { return }
        let bpm = quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        applyHeartRate(bpm)
    }

    private func fetchLatestHeartRate() {
        guard let sampleType = HKObjectType.quantityType(forIdentifier: .heartRate) else { return }
        let sortDescriptor = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)

        let predicate = HKQuery.predicateForSamples(withStart: Date().addingTimeInterval(-180), end: nil, options: [])
        let query = HKSampleQuery(sampleType: sampleType, predicate: predicate, limit: 5, sortDescriptors: [sortDescriptor]) { [weak self] _, samples, _ in
            self?.handleHeartRateSamples(samples)
        }
        healthStore.execute(query)
    }

    nonisolated private func handleHeartRateSamples(_ samples: [HKSample]?) {
        let quantitySamples = (samples ?? []).compactMap { $0 as? HKQuantitySample }
        guard let sample = quantitySamples.max(by: { $0.endDate < $1.endDate }) else { return }
        let bpm = sample.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        Task { @MainActor in
            self.applyHeartRate(bpm)
        }
    }

    private func applyHeartRate(_ bpm: Double) {
        guard bpm > 30, bpm < 220 else { return }
        currentHeartRate = bpm
        heartRateWatchTask?.cancel()

        if calibrationHeartRates.count < 40 {
            calibrationHeartRates.append(bpm)
        }

        if baselineHeartRate == nil {
            baselineHeartRate = bpm
        }

        guard isMonitoring, !isAlertTriggered, let baselineHeartRate else {
            sendTelemetryIfNeeded()
            return
        }

        if stillSecondsCount > 5 {
            updateRiskScore()
            evaluateAlertState()
        }

        sendTelemetryIfNeeded()
    }

    private func evaluateAlertState() {
        if recentArmDrop && stillAfterDrop >= 3.0 && !isAlertTriggered {
            drowsinessScore = max(drowsinessScore, alertThreshold)
            triggerAlert()
            return
        }

        if stillSecondsCount >= alertStillnessLimit && supportingSleepSign && !isAlertTriggered {
            drowsinessScore = max(drowsinessScore, alertThreshold)
            triggerAlert()
            return
        }

        if stillSecondsCount >= (isVehicleStopped ? 42 : 38) && !isAlertTriggered {
            drowsinessScore = max(drowsinessScore, alertThreshold)
            triggerAlert()
            return
        }

        if recentArmDrop || stillSecondsCount >= attentionStillnessLimit {
            isAttentionWarning = true
            if !isCalibrating {
                statusMessage = recentArmDrop ? "Braccio sceso dal volante" : "Attenzione: calo di vigilanza"
            }
            let now = Date()
            if lastAttentionHaptic == nil || now.timeIntervalSince(lastAttentionHaptic!) > 6 {
                WKInterfaceDevice.current().play(.notification)
                lastAttentionHaptic = now
            }
        } else {
            isAttentionWarning = false
            if isMonitoring && !isAlertTriggered {
                statusMessage = currentHeartRate > 0 ? "Monitoraggio attivo" : statusMessage
            }
        }
    }

    func triggerAlert(restAreaName: String? = nil, distanceKm: Double? = nil) {
        isAlertTriggered = true
        isAttentionWarning = false
        statusMessage = "PERICOLO: COLPO DI SONNO"
        if let restAreaName {
            self.restAreaName = restAreaName
        }
        if let distanceKm {
            self.restAreaDistanceKm = distanceKm
        }

        WatchConnectivityManager.shared.notifyDrowsinessDetected(
            restAreaName: self.restAreaName,
            distanceKm: self.restAreaDistanceKm
        )
        TripLogStore.shared.record("alert", detail: "Allarme sonno · rischio \(Int(drowsinessScore))%")
        DriveSessionRecorder.shared.recordEvent("alert")

        hapticTask?.cancel()
        hapticTask = Task {
            while isAlertTriggered && !Task.isCancelled {
                WKInterfaceDevice.current().play(.stop)
                try? await Task.sleep(nanoseconds: 200_000_000)
                WKInterfaceDevice.current().play(.directionUp)
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }

    func updateAlertRestArea(name: String, distanceKm: Double) {
        restAreaName = name
        restAreaDistanceKm = distanceKm
        if isAlertTriggered {
            WatchConnectivityManager.shared.notifyDrowsinessDetected(restAreaName: name, distanceKm: distanceKm)
        }
    }

    func markRestAreaUnavailable(_ message: String) {
        restAreaName = message
        restAreaDistanceKm = nil
        if isAlertTriggered {
            WatchConnectivityManager.shared.notifyDrowsinessDetected(restAreaName: message, distanceKm: nil)
        }
    }

    func simulateDrowsinessAlert() {
        drowsinessScore = 85
        triggerAlert()
    }

    func markFeelingWell() {
        let kind = isAlertTriggered ? "falso_allarme" : "sto_bene"
        DriveSessionRecorder.shared.recordEvent(kind)
        TripLogStore.shared.record(kind, detail: "\(kind == "falso_allarme" ? "Falso allarme" : "Sto bene") · rischio \(Int(drowsinessScore))% · fermo \(Int(stillSeconds))s")
        WKInterfaceDevice.current().play(.click)
        if isAlertTriggered {
            dismissAlert()
        }
    }

    func markTrafficLight() {
        DriveSessionRecorder.shared.recordEvent("semaforo")
        TripLogStore.shared.record("semaforo", detail: "Semaforo · fermo \(Int(stillSeconds))s")
        WKInterfaceDevice.current().play(.click)
    }

    func dismissAlert() {
        let wasAlert = isAlertTriggered
        isAlertTriggered = false
        isAttentionWarning = false
        drowsinessScore = 0
        stillSecondsCount = 0
        stillSeconds = 0
        lastHeadNodAt = nil
        lastArmDropAt = nil
        stillAfterDrop = 0
        dropCandidateAt = nil
        dropCandidateGravity = nil
        dropHoldSeconds = 0
        wheelGravity = nil
        gravityHistory.removeAll()
        motionWindow.removeAll()
        statusMessage = isMonitoring ? "Monitoraggio attivo" : "In attesa"
        hapticTask?.cancel()
        hapticTask = nil
        WatchConnectivityManager.shared.notifyAlertDismissed()
        if wasAlert {
            TripLogStore.shared.record("dismiss", detail: "Allarme disattivato dal conducente")
        }
    }

    func stopMonitoring() {
        isMonitoring = false
        isCalibrating = false
        calibrationTask?.cancel()
        calibrationTask = nil
        heartRateWatchTask?.cancel()
        heartRateWatchTask = nil
        if let heartRateQuery {
            healthStore.stop(heartRateQuery)
            self.heartRateQuery = nil
        }
        motionManager.stopDeviceMotionUpdates()
        dismissAlert()
        DriveSessionRecorder.shared.stop()
        workoutSession?.end()
        workoutBuilder?.endCollection(withEnd: Date()) { _, _ in }
        workoutDataSource = nil
        statusMessage = "Monitoraggio fermato"
        TripLogStore.shared.record("stop", detail: "Monitoraggio fermato")
        WatchConnectivityManager.shared.sendTelemetry(
            heartRate: currentHeartRate,
            score: 0,
            status: statusMessage,
            isMonitoring: false
        )
    }

    private func sendTelemetryIfNeeded() {
        let now = Date()
        if let lastTelemetrySent, now.timeIntervalSince(lastTelemetrySent) < 2 {
            return
        }
        lastTelemetrySent = now
        WatchConnectivityManager.shared.sendTelemetry(
            heartRate: currentHeartRate,
            score: drowsinessScore,
            status: statusMessage,
            isMonitoring: isMonitoring
        )
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            self.statusMessage = "Sessione battito non attiva"
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        guard let hrType = HKObjectType.quantityType(forIdentifier: .heartRate),
              collectedTypes.contains(hrType),
              let quantity = workoutBuilder.statistics(for: hrType)?.mostRecentQuantity() else { return }
        let bpm = quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        Task { @MainActor in
            self.applyHeartRate(bpm)
        }
    }
}
