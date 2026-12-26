import Foundation

struct YearRecapCar: Hashable, Sendable {
    let source: String
    let carID: Int
}

/// Remembers which recaps were watched and which reminders were closed, per car and year.
@MainActor
@Observable
final class YearRecapStore {
    private(set) var seen: Set<String>
    private(set) var dismissed: Set<String>

    private let defaults: UserDefaults
    private static let seenKey = "tesstats.recap.seen"
    private static let dismissedKey = "tesstats.recap.dismissed"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        seen = Set(defaults.stringArray(forKey: Self.seenKey) ?? [])
        dismissed = Set(defaults.stringArray(forKey: Self.dismissedKey) ?? [])
    }

    private func id(_ year: Int, _ car: YearRecapCar) -> String { "\(car.source)|\(car.carID)|\(year)" }

    func isSeen(_ year: Int, car: YearRecapCar) -> Bool { seen.contains(id(year, car)) }
    func isDismissed(_ year: Int, car: YearRecapCar) -> Bool { dismissed.contains(id(year, car)) }

    func markSeen(_ year: Int, car: YearRecapCar) {
        guard seen.insert(id(year, car)).inserted else { return }
        defaults.set(seen.sorted(), forKey: Self.seenKey)
    }

    /// Closes the reminder on the dashboard. The recap itself stays available in Stats.
    func dismiss(_ year: Int, car: YearRecapCar) {
        guard dismissed.insert(id(year, car)).inserted else { return }
        defaults.set(dismissed.sorted(), forKey: Self.dismissedKey)
    }

    func clear() {
        seen = []
        dismissed = []
        defaults.removeObject(forKey: Self.seenKey)
        defaults.removeObject(forKey: Self.dismissedKey)
    }
}
