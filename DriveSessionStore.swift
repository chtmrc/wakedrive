import Foundation
import CoreLocation
import WatchConnectivity

struct DriveSample: Codable, Identifiable {
    var id: TimeInterval { t }
    let t: TimeInterval
    let hr: Double
    let motion: Double
    let motionPeak: Double
    let still: Double
    let score: Double
    let speedKmh: Double?
    let lat: Double?
    let lon: Double?
    let accuracy: Double?
    let alert: Bool
    let attention: Bool
}

struct DriveEvent: Codable, Identifiable {
    var id: String { "\(t)-\(kind)" }
    let t: TimeInterval
    let kind: String
    let hr: Double
    let motion: Double
    let still: Double
    let score: Double
    let speedKmh: Double?
    let lat: Double?
    let lon: Double?
    let alert: Bool
}

struct DriveSession: Codable, Identifiable {
    let id: UUID
    let startedAt: Date
    var endedAt: Date?
    let label: String
    let wrist: String
    let driverState: String
    var samples: [DriveSample]
    var events: [DriveEvent]
    var profile: DriveNormalProfile?
}

struct DriveNormalProfile: Codable {
    let movingAvgHeartRate: Double
    let stoppedAvgHeartRate: Double
    let movingAvgMotion: Double
    let stoppedAvgMotion: Double
    let movingMaxStill: Double
    let stoppedMaxStill: Double
    let stillWhileStoppedCount: Int
    let stillWhileMovingCount: Int
}

struct DriveSessionSummary: Identifiable {
    let id: UUID
    let startedAt: Date
    let endedAt: Date?
    let durationSeconds: Double
    let sampleCount: Int
    let stoBeneCount: Int
    let alertCount: Int
    let attentionCount: Int
    let averageHeartRate: Double
    let averageSpeedKmh: Double
    let stoppedSeconds: Double
    let movingSeconds: Double
    let maxStillSeconds: Double
    let alertsWhileStopped: Int
    let alertsWhileMoving: Int
    let falseAlarmCount: Int
    let trafficLightCount: Int
    let hardBrakeCount: Int
    let fileURL: URL
}

enum DriveSessionFiles {
    static var directory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("WakeDriveSessions", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func url(for id: UUID) -> URL {
        directory.appendingPathComponent("session-\(id.uuidString).json")
    }

    static func csvURL(for id: UUID) -> URL {
        directory.appendingPathComponent("session-\(id.uuidString).csv")
    }

    static func save(_ session: DriveSession) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(session)
        try data.write(to: url(for: session.id), options: .atomic)
        try csv(from: session).write(to: csvURL(for: session.id), atomically: true, encoding: .utf8)
    }

    static func load(from url: URL) -> DriveSession? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(DriveSession.self, from: data)
    }

    static func csv(from session: DriveSession) -> String {
        var lines = ["timestamp,heartRate,motion,motionPeak,stillSeconds,riskScore,speedKmh,lat,lon,accuracy,alert,attention,event"]
        let eventsBySecond = Dictionary(grouping: session.events, by: { Int($0.t) })
        for sample in session.samples {
            let event = eventsBySecond[Int(sample.t)]?.map(\.kind).joined(separator: "|") ?? ""
            lines.append([
                iso(sample.t),
                format(sample.hr),
                format(sample.motion),
                format(sample.motionPeak),
                format(sample.still),
                format(sample.score),
                sample.speedKmh.map(format) ?? "",
                sample.lat.map { String($0) } ?? "",
                sample.lon.map { String($0) } ?? "",
                sample.accuracy.map(format) ?? "",
                sample.alert ? "1" : "0",
                sample.attention ? "1" : "0",
                event
            ].joined(separator: ","))
        }
        for event in session.events where !session.samples.contains(where: { Int($0.t) == Int(event.t) }) {
            lines.append([
                iso(event.t),
                format(event.hr),
                format(event.motion),
                "",
                format(event.still),
                format(event.score),
                event.speedKmh.map(format) ?? "",
                event.lat.map { String($0) } ?? "",
                event.lon.map { String($0) } ?? "",
                "",
                event.alert ? "1" : "0",
                "",
                event.kind
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    static func summary(for session: DriveSession, fileURL: URL) -> DriveSessionSummary {
        let end = session.endedAt ?? session.samples.last.map { Date(timeIntervalSince1970: $0.t) } ?? session.startedAt
        let duration = max(0, end.timeIntervalSince(session.startedAt))
        let hrValues = session.samples.map(\.hr).filter { $0 > 30 }
        let speeds = session.samples.compactMap(\.speedKmh).filter { $0 >= 0 }
        var stopped = 0.0
        var moving = 0.0
        for sample in session.samples {
            if let speed = sample.speedKmh, speed >= 0 {
                if speed < 3 {
                    stopped += 1
                } else {
                    moving += 1
                }
            }
        }
        let alerts = session.events.filter { $0.kind == "alert" }
        return DriveSessionSummary(
            id: session.id,
            startedAt: session.startedAt,
            endedAt: session.endedAt,
            durationSeconds: duration,
            sampleCount: session.samples.count,
            stoBeneCount: session.events.filter { $0.kind == "sto_bene" }.count,
            alertCount: alerts.count,
            attentionCount: session.events.filter { $0.kind == "attention" }.count,
            averageHeartRate: hrValues.isEmpty ? 0 : hrValues.reduce(0, +) / Double(hrValues.count),
            averageSpeedKmh: speeds.isEmpty ? 0 : speeds.reduce(0, +) / Double(speeds.count),
            stoppedSeconds: stopped,
            movingSeconds: moving,
            maxStillSeconds: session.samples.map(\.still).max() ?? 0,
            alertsWhileStopped: alerts.filter { ($0.speedKmh ?? 99) < 3 }.count,
            alertsWhileMoving: alerts.filter { ($0.speedKmh ?? 0) >= 3 }.count,
            falseAlarmCount: session.events.filter { $0.kind == "falso_allarme" }.count,
            trafficLightCount: session.events.filter { $0.kind == "semaforo" }.count,
            hardBrakeCount: session.events.filter { $0.kind == "frenata" }.count,
            fileURL: fileURL
        )
    }

    static func makeProfile(from samples: [DriveSample]) -> DriveNormalProfile {
        let moving = samples.filter { ($0.speedKmh ?? 0) >= 8 }
        let stopped = samples.filter { ($0.speedKmh ?? 99) < 3 }
        return DriveNormalProfile(
            movingAvgHeartRate: average(moving.map(\.hr).filter { $0 > 30 }),
            stoppedAvgHeartRate: average(stopped.map(\.hr).filter { $0 > 30 }),
            movingAvgMotion: average(moving.map(\.motion)),
            stoppedAvgMotion: average(stopped.map(\.motion)),
            movingMaxStill: moving.map(\.still).max() ?? 0,
            stoppedMaxStill: stopped.map(\.still).max() ?? 0,
            stillWhileStoppedCount: stopped.filter { $0.still >= 5 }.count,
            stillWhileMovingCount: moving.filter { $0.still >= 5 }.count
        )
    }

    private static func average(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Double(values.count)
    }

    private static func iso(_ t: TimeInterval) -> String {
        ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: t))
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.3f", value)
    }
}

#if os(watchOS)
@MainActor
final class DriveLocationTracker: NSObject, CLLocationManagerDelegate {
    static let shared = DriveLocationTracker()

    private let manager = CLLocationManager()
    private(set) var lastLocation: CLLocation?
    private(set) var lastValidSpeedKmh: Double?
    private(set) var lastSpeedDate: Date?

    var freshSpeedKmh: Double? {
        guard let lastLocation, lastLocation.speed >= 0 else { return nil }
        guard Date().timeIntervalSince(lastLocation.timestamp) <= 8 else { return nil }
        return lastLocation.speed * 3.6
    }

    var recentSpeedKmh: Double? {
        if let freshSpeedKmh {
            return freshSpeedKmh
        }
        guard let lastValidSpeedKmh, let lastSpeedDate else { return nil }
        guard Date().timeIntervalSince(lastSpeedDate) <= 15 else { return nil }
        return lastValidSpeedKmh
    }

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 2
        manager.activityType = .automotiveNavigation
        manager.allowsBackgroundLocationUpdates = true
    }

    func start() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in
            self.lastLocation = last
            if last.speed >= 0 {
                self.lastValidSpeedKmh = last.speed * 3.6
                self.lastSpeedDate = last.timestamp
            }
        }
    }
}

@MainActor
final class DriveSessionRecorder: ObservableObject {
    static let shared = DriveSessionRecorder()

    @Published private(set) var isRecording = false
    @Published private(set) var sampleCount = 0
    @Published private(set) var stoBeneCount = 0

    private var session: DriveSession?
    private var sampleTimer: Timer?
    private var snapshotProvider: (() -> DriveSnapshot)?
    private var lastAttentionLoggedAt: Date?
    private var lastStillStopLoggedAt: Date?
    private var lastHardBrakeLoggedAt: Date?
    private var recentSpeeds: [(Date, Double)] = []

    struct DriveSnapshot {
        let hr: Double
        let motion: Double
        let motionPeak: Double
        let still: Double
        let score: Double
        let alert: Bool
        let attention: Bool
    }

    func start(snapshotProvider: @escaping () -> DriveSnapshot) {
        stop(save: false)
        self.snapshotProvider = snapshotProvider
        let started = Date()
        session = DriveSession(
            id: UUID(),
            startedAt: started,
            endedAt: nil,
            label: "guida_normale_servizio",
            wrist: "destro",
            driverState: "vigile",
            samples: [],
            events: [],
            profile: nil
        )
        isRecording = true
        sampleCount = 0
        stoBeneCount = 0
        lastAttentionLoggedAt = nil
        lastStillStopLoggedAt = nil
        lastHardBrakeLoggedAt = nil
        recentSpeeds = []
        DriveLocationTracker.shared.start()
        recordEvent("start")
        persist()
        sampleTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.captureSample()
            }
        }
        captureSample()
    }

    func captureSample() {
        guard isRecording, var current = session, let snapshot = snapshotProvider?() else { return }
        let location = DriveLocationTracker.shared.lastLocation
        let speed = speedKmh(from: location)
        let sample = DriveSample(
            t: Date().timeIntervalSince1970,
            hr: snapshot.hr,
            motion: snapshot.motion,
            motionPeak: snapshot.motionPeak,
            still: snapshot.still,
            score: snapshot.score,
            speedKmh: speed,
            lat: location?.coordinate.latitude,
            lon: location?.coordinate.longitude,
            accuracy: location?.horizontalAccuracy,
            alert: snapshot.alert,
            attention: snapshot.attention
        )
        current.samples.append(sample)
        session = current
        sampleCount = current.samples.count

        if snapshot.attention && !snapshot.alert {
            let now = Date()
            if lastAttentionLoggedAt == nil || now.timeIntervalSince(lastAttentionLoggedAt!) > 8 {
                recordEvent("attention")
                lastAttentionLoggedAt = now
            }
        }

        detectContextEvents(sample: sample, still: snapshot.still)

        if current.samples.count % 15 == 0 {
            persist()
        }
        if current.samples.count % 60 == 0 {
            WatchConnectivityManager.shared.transferDriveSession(at: DriveSessionFiles.url(for: current.id))
        }
    }

    private func detectContextEvents(sample: DriveSample, still: Double) {
        let now = Date()
        if let speed = sample.speedKmh {
            recentSpeeds.append((now, speed))
            recentSpeeds.removeAll { now.timeIntervalSince($0.0) > 3 }
            if recentSpeeds.count >= 2 {
                let oldest = recentSpeeds.first!.1
                let drop = oldest - speed
                if drop >= 18, lastHardBrakeLoggedAt == nil || now.timeIntervalSince(lastHardBrakeLoggedAt!) > 8 {
                    recordEvent("frenata")
                    lastHardBrakeLoggedAt = now
                }
            }
        }

        if let speed = sample.speedKmh, speed < 3, still >= 8 {
            if lastStillStopLoggedAt == nil || now.timeIntervalSince(lastStillStopLoggedAt!) > 20 {
                recordEvent("sosta_polso_fermo")
                lastStillStopLoggedAt = now
            }
        }
    }

    func recordEvent(_ kind: String) {
        guard isRecording, var current = session else { return }
        let snapshot = snapshotProvider?()
        let location = DriveLocationTracker.shared.lastLocation
        let event = DriveEvent(
            t: Date().timeIntervalSince1970,
            kind: kind,
            hr: snapshot?.hr ?? 0,
            motion: snapshot?.motion ?? 0,
            still: snapshot?.still ?? 0,
            score: snapshot?.score ?? 0,
            speedKmh: speedKmh(from: location),
            lat: location?.coordinate.latitude,
            lon: location?.coordinate.longitude,
            alert: snapshot?.alert ?? false
        )
        current.events.append(event)
        session = current
        if kind == "sto_bene" {
            stoBeneCount += 1
        }
        persist()
        WatchConnectivityManager.shared.sendAcquisitionEvent(kind: kind, event: event)
    }

    func stop(save: Bool = true) {
        sampleTimer?.invalidate()
        sampleTimer = nil
        DriveLocationTracker.shared.stop()
        guard var current = session else {
            isRecording = false
            snapshotProvider = nil
            return
        }
        if save {
            recordEvent("stop")
            current = session ?? current
            current.endedAt = Date()
            current.profile = DriveSessionFiles.makeProfile(from: current.samples)
            session = current
            persist()
            WatchConnectivityManager.shared.transferDriveSession(at: DriveSessionFiles.url(for: current.id))
        }
        isRecording = false
        snapshotProvider = nil
        session = save ? current : nil
    }

    private func persist() {
        guard let session else { return }
        try? DriveSessionFiles.save(session)
    }

    private func speedKmh(from location: CLLocation?) -> Double? {
        guard let location, location.speed >= 0 else { return nil }
        return location.speed * 3.6
    }
}
#endif

#if os(iOS)
@MainActor
final class DriveSessionArchive: ObservableObject {
    static let shared = DriveSessionArchive()

    @Published private(set) var summaries: [DriveSessionSummary] = []

    private init() {
        reload()
    }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: DriveSessionFiles.directory,
            includingPropertiesForKeys: nil
        )) ?? []
        summaries = files
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> DriveSessionSummary? in
                guard let session = DriveSessionFiles.load(from: url) else { return nil }
                return DriveSessionFiles.summary(for: session, fileURL: url)
            }
            .sorted { $0.startedAt > $1.startedAt }
    }

    func importSession(from temporaryURL: URL) {
        guard let session = DriveSessionFiles.load(from: temporaryURL) else { return }
        try? DriveSessionFiles.save(session)
        reload()
        TripLogStore.shared.record(
            "session",
            detail: "Sessione acquisita · \(session.samples.count) campioni · Sto bene \(session.events.filter { $0.kind == "sto_bene" }.count)"
        )
    }

    func csvURL(for summary: DriveSessionSummary) -> URL {
        DriveSessionFiles.csvURL(for: summary.id)
    }
}
#endif
