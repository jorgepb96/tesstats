import Foundation

enum MaintenanceKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case tireRotation, cabinFilter, brakeFluid, tires, inspection, warranty, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tireRotation: L("Tyre rotation")
        case .cabinFilter: L("Cabin air filter")
        case .brakeFluid: L("Brake fluid check")
        case .tires: L("New tyres")
        case .inspection: L("Vehicle inspection")
        case .warranty: L("End of warranty")
        case .other: L("Other")
        }
    }

    var icon: String {
        switch self {
        case .tireRotation: "arrow.triangle.2.circlepath"
        case .cabinFilter: "air.purifier"
        case .brakeFluid: "drop.fill"
        case .tires: "tire"
        case .inspection: "checkmark.seal"
        case .warranty: "shield.lefthalf.filled"
        case .other: "wrench.and.screwdriver"
        }
    }

    /// Editable starting points, not advice: intervals depend on the model and the country.
    var suggestedEveryKm: Double? { self == .tireRotation ? 10_000 : nil }
    var suggestedEveryMonths: Int? {
        switch self {
        case .cabinFilter: 24
        case .brakeFluid: 48
        default: nil
        }
    }
}

enum MaintenanceStage: Int, Codable, Comparable, Sendable {
    case ok, soon, overdue
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// The car a reminder belongs to. The VIN, once known, keeps reminders attached when the
/// server address changes (home IP to domain, for example), which changes `source`.
struct MaintenanceCar: Equatable, Sendable {
    var source: String
    var carID: Int
    var vin: String?
}

struct MaintenanceItem: Identifiable, Codable, Equatable, Sendable {
    struct Completion: Codable, Equatable, Sendable {
        var date: Date
        var odometerKm: Double?
    }

    var id = UUID()
    var source: String
    var carID: Int
    var vin: String?
    var kind: MaintenanceKind
    /// Empty means "use the kind's own name", so it follows the app language.
    var customTitle = ""
    var dueKm: Double?
    var dueDate: Date?
    var everyKm: Double?
    var everyMonths: Int?
    var history: [Completion] = []
    /// Highest distance stage already announced for the current `dueKm`.
    var announcedKmStage: MaintenanceStage = .ok

    var title: String { customTitle.isEmpty ? kind.title : customTitle }
    /// A one-off that has been done: nothing left to remind about.
    var isFinished: Bool { dueKm == nil && dueDate == nil }

    // Warn 1,000 km or 30 days ahead, less for short intervals so they are not always "soon".
    var leadKm: Double { min(1_000, (everyKm ?? .infinity) * 0.1) }
    var leadDays: Int { min(30, everyMonths.map { max(1, $0 * 5) } ?? 30) }

    func belongs(to car: MaintenanceCar) -> Bool {
        if let vin, let other = car.vin { return vin == other }
        return source == car.source && carID == car.carID
    }

    func remainingKm(odometerKm: Double?) -> Double? {
        guard let dueKm, let odometerKm else { return nil }
        return dueKm - odometerKm
    }

    func remainingDays(now: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard let dueDate else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                       to: calendar.startOfDay(for: dueDate)).day
    }

    func kmStage(odometerKm: Double?) -> MaintenanceStage {
        guard let left = remainingKm(odometerKm: odometerKm) else { return .ok }
        return left <= 0 ? .overdue : left <= leadKm ? .soon : .ok
    }

    func dateStage(now: Date = Date(), calendar: Calendar = .current) -> MaintenanceStage {
        guard let days = remainingDays(now: now, calendar: calendar) else { return .ok }
        return days < 0 ? .overdue : days <= leadDays ? .soon : .ok
    }

    /// Whichever comes first, distance or date.
    func stage(odometerKm: Double?, now: Date = Date(), calendar: Calendar = .current) -> MaintenanceStage {
        max(kmStage(odometerKm: odometerKm), dateStage(now: now, calendar: calendar))
    }

    /// Records the work and moves the due point one interval past it. Without an interval the
    /// reminder is finished.
    mutating func markDone(on date: Date, odometerKm: Double?, calendar: Calendar = .current) {
        history.insert(Completion(date: date, odometerKm: odometerKm), at: 0)
        if let everyKm {
            // Without an odometer reading, count from the previous due point.
            dueKm = (odometerKm ?? dueKm).map { $0 + everyKm }
        } else {
            dueKm = nil
        }
        dueDate = everyMonths.flatMap { calendar.date(byAdding: .month, value: $0, to: date) }
        announcedKmStage = .ok
    }
}

/// A date reminder handed to the system, which delivers it even with the app closed.
struct MaintenanceReminder: Equatable, Sendable {
    let id: String
    let title: String
    let body: String
    let date: Date

    static let idPrefix = "maintenance-date-"
    /// iOS keeps 64 pending notifications per app; leave room for others.
    static let limit = 40

    /// One notice when it becomes "soon" and one on the day, both at 10:00.
    static func plan(for items: [MaintenanceItem], now: Date = Date(), calendar: Calendar = .current) -> [MaintenanceReminder] {
        items.flatMap { item -> [MaintenanceReminder] in
            guard let due = item.dueDate,
                  let dueMorning = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: due),
                  let early = calendar.date(byAdding: .day, value: -item.leadDays, to: dueMorning) else { return [] }
            return [
                MaintenanceReminder(id: "\(idPrefix)\(item.id.uuidString)-soon", title: item.title,
                                    body: L("Due on \(AppDate.mediumDate(due))."), date: early),
                MaintenanceReminder(id: "\(idPrefix)\(item.id.uuidString)-due", title: item.title,
                                    body: L("Due today."), date: dueMorning)
            ]
        }
        .filter { $0.date > now }
        .sorted { $0.date < $1.date }
        .prefix(limit)
        .map { $0 }
    }
}
