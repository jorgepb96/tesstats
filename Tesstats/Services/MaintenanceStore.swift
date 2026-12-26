import Foundation
import CryptoKit

/// Maintenance reminders, stored only on this device. Every car's reminders live in one list,
/// so date notices keep working for the cars that are not on screen.
@MainActor
@Observable
final class MaintenanceStore {
    private(set) var items: [MaintenanceItem] = []

    @ObservationIgnored var onChange: (([MaintenanceItem]) -> Void)?
    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = "tesstats.maintenance") {
        self.defaults = defaults
        self.key = key
        if let data = defaults.data(forKey: key),
           let stored = try? JSONDecoder().decode([MaintenanceItem].self, from: data) {
            items = stored
        }
    }

    /// Hashed because the identity contains server addresses and user names.
    static func source(for identity: String) -> String {
        SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static let demoSource = source(for: "demo")

    /// Most urgent first; finished one-offs last.
    func items(for car: MaintenanceCar, odometerKm: Double?, now: Date = Date()) -> [MaintenanceItem] {
        func rank(_ item: MaintenanceItem) -> Int {
            item.isFinished ? 3 : 2 - item.stage(odometerKm: odometerKm, now: now).rawValue
        }
        /// Rough common scale to order by: 40 km counts as one day.
        func distance(_ item: MaintenanceItem) -> Double {
            min(item.remainingDays(now: now).map(Double.init) ?? .infinity,
                item.remainingKm(odometerKm: odometerKm).map { $0 / 40 } ?? .infinity)
        }
        return items.filter { $0.belongs(to: car) }.sorted {
            let a = (rank($0), distance($0)), b = (rank($1), distance($1))
            return a == b ? $0.title < $1.title : a < b
        }
    }

    /// Add or replace. What is already close when you type it in is not announced again.
    func save(_ item: MaintenanceItem, odometerKm: Double?) {
        var item = item
        item.announcedKmStage = item.kmStage(odometerKm: odometerKm)
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        } else {
            items.append(item)
        }
        persist()
    }

    func delete(_ id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }

    func markDone(_ id: UUID, on date: Date, odometerKm: Double?) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].markDone(on: date, odometerKm: odometerKm)
        persist()
    }

    /// Reminders that crossed a distance threshold since the last reading, each stage once.
    func crossings(car: MaintenanceCar, odometerKm: Double) -> [MaintenanceItem] {
        guard odometerKm.isFinite, odometerKm > 0 else { return [] }
        var crossed: [MaintenanceItem] = []
        for index in items.indices where items[index].belongs(to: car) {
            let stage = items[index].kmStage(odometerKm: odometerKm)
            guard stage > items[index].announcedKmStage else { continue }
            items[index].announcedKmStage = stage
            crossed.append(items[index])
        }
        if !crossed.isEmpty { persist() }
        return crossed
    }

    /// Remember the VIN once TeslaMate reports it, so reminders survive a new server address.
    func attachVIN(for car: MaintenanceCar) {
        guard let vin = car.vin, !vin.isEmpty, car.source != Self.demoSource else { return }
        var changed = false
        for index in items.indices where items[index].vin == nil && items[index].belongs(to: car) {
            items[index].vin = vin
            changed = true
        }
        if changed { persist() }
    }

    /// Sample reminders for demo mode, added only while it has none.
    func seedDemoIfNeeded(now: Date = Date(), calendar: Calendar = .current) {
        guard !items.contains(where: { $0.source == Self.demoSource }) else { return }
        func item(_ kind: MaintenanceKind) -> MaintenanceItem {
            MaintenanceItem(source: Self.demoSource, carID: 1, kind: kind,
                            everyKm: kind.suggestedEveryKm, everyMonths: kind.suggestedEveryMonths)
        }
        var rotation = item(.tireRotation)
        rotation.dueKm = 29_100
        var filter = item(.cabinFilter)
        filter.dueDate = calendar.date(byAdding: .month, value: 5, to: now)
        var warranty = item(.warranty)
        warranty.dueDate = calendar.date(byAdding: .month, value: 20, to: now)
        warranty.dueKm = 80_000
        items += [rotation, filter, warranty]
        persist()
    }

    func clear() {
        items = []
        persist()
        defaults.removeObject(forKey: key)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) { defaults.set(data, forKey: key) }
        onChange?(items)
    }
}
