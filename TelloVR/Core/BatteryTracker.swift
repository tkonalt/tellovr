import Foundation
import Combine

/// Per-battery history so a weak battery stands out.
struct BatteryRecord: Codable, Equatable, Identifiable {
    var id: String { label }
    var label: String
    var flights: Int = 0
    var totalFlightSeconds: Double = 0
    var totalPercentUsed: Double = 0
    var lastUsed: Date?
    var lastEndPercent: Int?

    /// Average % used per minute of flight (nil until there is at least a minute of data).
    var drainPerMinute: Double? {
        guard totalFlightSeconds >= 60 else { return nil }
        return totalPercentUsed / (totalFlightSeconds / 60)
    }

    /// Estimated full-battery flight time in minutes.
    var estimatedMinutes: Double? {
        guard let d = drainPerMinute, d > 0.01 else { return nil }
        return 90 / d // usable ~100% → 10% (auto-land)
    }

    mutating func addFlight(startPercent: Int, endPercent: Int, seconds: Double, at date: Date) {
        guard seconds.isFinite, seconds > 0 else { return }
        flights += 1
        totalFlightSeconds += seconds
        totalPercentUsed += Double(max(0, startPercent - endPercent))
        lastUsed = date
        lastEndPercent = endPercent
    }
}

enum BatteryStats {
    static let labels = ["A", "B", "C", "D", "E", "F"]

    /// A battery is flagged when it drains 25% faster than the average of the others, once it and
    /// at least one other battery have 3+ flights.
    static func isWeak(_ record: BatteryRecord, among all: [BatteryRecord]) -> Bool {
        guard record.flights >= 3, let mine = record.drainPerMinute else { return false }
        let others = all.filter { $0.label != record.label && $0.flights >= 3 }.compactMap(\.drainPerMinute)
        guard !others.isEmpty else { return false }
        let avg = others.reduce(0, +) / Double(others.count)
        return mine > avg * 1.25
    }

    /// Battery to suggest after a fresh battery is fitted: the least recently used one that isn't
    /// the current one.
    static func suggestNext(current: Int, records: [BatteryRecord]) -> Int {
        guard records.count > 1 else { return 0 }
        let candidates = records.indices.filter { $0 != current }
        return candidates.min { (records[$0].lastUsed ?? .distantPast) < (records[$1].lastUsed ?? .distantPast) } ?? current
    }
}

/// Stores the battery records (UserDefaults JSON) and tracks the flight in progress.
final class BatteryTracker: ObservableObject {
    private static let recordsKey = "batteryRecords"
    private static let selectedKey = "batterySelected"

    @Published private(set) var records: [BatteryRecord]
    @Published var selected: Int { didSet { store.set(selected, forKey: BatteryTracker.selectedKey) } }

    private let store: UserDefaults
    private var flightStart: (date: Date, percent: Int)?

    init(store: UserDefaults = .standard) {
        self.store = store
        let loaded: [BatteryRecord]
        if let data = store.data(forKey: BatteryTracker.recordsKey),
           let decoded = try? JSONDecoder().decode([BatteryRecord].self, from: data), !decoded.isEmpty {
            loaded = decoded
        } else {
            loaded = BatteryStats.labels.prefix(3).map { BatteryRecord(label: $0) }
        }
        let s = store.integer(forKey: BatteryTracker.selectedKey)
        records = loaded
        selected = min(max(0, s), loaded.count - 1)
    }

    var current: BatteryRecord { records[min(selected, records.count - 1)] }

    func setCount(_ n: Int) {
        let n = min(BatteryStats.labels.count, max(1, n))
        if n > records.count {
            for i in records.count..<n { records.append(BatteryRecord(label: BatteryStats.labels[i])) }
        } else if n < records.count {
            records.removeLast(records.count - n)
        }
        if selected >= records.count { selected = records.count - 1 }
        save()
    }

    func select(_ index: Int) {
        guard records.indices.contains(index) else { return }
        selected = index
    }

    func cycle() {
        select((selected + 1) % max(1, records.count))
    }

    func reset(_ index: Int) {
        guard records.indices.contains(index) else { return }
        records[index] = BatteryRecord(label: records[index].label)
        save()
    }

    /// Called when a battery reading arrives after a (re)connection. If the reading is well above
    /// where the selected battery finished last time, a different battery was probably fitted.
    func batteryFitted(percent: Int) {
        if let end = current.lastEndPercent, percent >= end + 15 {
            select(BatteryStats.suggestNext(current: selected, records: records))
        }
    }

    func flightStarted(percent: Int?) {
        flightStart = percent.map { (Date(), $0) }
    }

    func flightEnded(percent: Int?) {
        guard let start = flightStart else { return }
        flightStart = nil
        let seconds = Date().timeIntervalSince(start.date)
        guard seconds > 5, let end = percent else { return }
        records[selected].addFlight(startPercent: start.percent, endPercent: end, seconds: seconds, at: Date())
        save()
    }

    func isWeak(_ record: BatteryRecord) -> Bool { BatteryStats.isWeak(record, among: records) }

    private func save() {
        if let data = try? JSONEncoder().encode(records) {
            store.set(data, forKey: BatteryTracker.recordsKey)
        }
    }
}
