import Foundation

struct TripLogEntry: Codable, Identifiable {
    let id: UUID
    let date: Date
    let kind: String
    let detail: String

    init(kind: String, detail: String, date: Date = Date()) {
        self.id = UUID()
        self.date = date
        self.kind = kind
        self.detail = detail
    }
}

@MainActor
final class TripLogStore: ObservableObject {
    static let shared = TripLogStore()

    @Published private(set) var entries: [TripLogEntry] = []

    private let storageKey = "wakedrive.tripLog"
    private let maxEntries = 80

    private init() {
        load()
    }

    func record(_ kind: String, detail: String) {
        entries.insert(TripLogEntry(kind: kind, detail: detail), at: 0)
        if entries.count > maxEntries {
            entries = Array(entries.prefix(maxEntries))
        }
        save()
    }

    func clear() {
        entries = []
        save()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return }
        entries = (try? JSONDecoder().decode([TripLogEntry].self, from: data)) ?? []
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}

enum WakeDriveSettings {
    static let serviceModeKey = "wakedrive.serviceMode"
    static let privacyAcceptedKey = "wakedrive.privacyAccepted"
    static let baselineHeartRateKey = "wakedrive.baselineHeartRate"
    static let permissionsRequestedKey = "wakedrive.permissionsRequestedAtLaunch"

    static var didRequestPermissionsAtLaunch: Bool {
        get { UserDefaults.standard.bool(forKey: permissionsRequestedKey) }
        set { UserDefaults.standard.set(newValue, forKey: permissionsRequestedKey) }
    }

    static var savedBaselineHeartRate: Double? {
        get {
            let value = UserDefaults.standard.double(forKey: baselineHeartRateKey)
            return value > 30 ? value : nil
        }
        set {
            if let newValue, newValue > 30 {
                UserDefaults.standard.set(newValue, forKey: baselineHeartRateKey)
            }
        }
    }

    static var isServiceModeEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: serviceModeKey) }
        set { UserDefaults.standard.set(newValue, forKey: serviceModeKey) }
    }

    static var isNightHours: Bool {
        let hour = Calendar.current.component(.hour, from: Date())
        return hour >= 22 || hour < 6
    }
}
