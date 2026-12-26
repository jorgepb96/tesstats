import Foundation

/// Everything the year-in-review story tells, computed on the device from the local history.
struct YearRecap: Sendable, Equatable {
    struct Route: Sendable, Equatable {
        let origin: String
        let destination: String
        let trips: Int
        let distanceKm: Double
    }
    struct Day: Sendable, Equatable {
        let date: Date
        let distanceKm: Double
        let trips: Int
    }
    struct Moment: Sendable, Equatable {
        let date: Date
        let value: Double
        var distanceKm: Double = 0
    }
    struct Savings: Sendable, Equatable {
        let fuelCost: Double
        let electricityCost: Double
        var amount: Double { fuelCost - electricityCost }
    }

    let year: Int
    /// False while the year is still running.
    let isComplete: Bool
    let trips: Int
    let distanceKm: Double
    let drivingMinutes: Int
    /// Change against the same dates of the year before, when that year was fully recorded.
    let distanceChangePercent: Double?
    /// January first.
    let monthlyKm: [Double]
    /// Days of the year (1 = 1 January) with at least one trip.
    let activeDays: Set<Int>
    let daysInYear: Int
    /// `Calendar` weekday, 1 = Sunday.
    let favoriteWeekday: Int?
    let topRoute: Route?
    let averageConsumptionWhPerKm: Double?

    let chargeSessions: Int
    let chargedKwh: Double
    let fastChargeShare: Double
    let chargeCost: Double
    let costIsEstimated: Bool
    let savings: Savings?
    let co2AvoidedKg: Double

    let longestTrip: Moment?
    let mostEfficientTrip: Moment?
    let biggestCharge: Moment?
    let busiestDay: Day?
    let coldestTrip: Moment?
    let hottestTrip: Moment?
    let personality: Personality

    var topMonth: Int? {
        guard let best = monthlyKm.max(), best > 0 else { return nil }
        return monthlyKm.firstIndex(of: best)
    }

    enum Personality: String, Sendable, CaseIterable {
        case nightOwl, earlyBird, longHauler, explorer, clockwork, featherFoot, freeSpirit
    }

    /// A familiar distance to measure the year against.
    enum Yardstick: Sendable, Equatable, CaseIterable {
        case camino, route66, transSiberian, equator, moon

        var km: Double {
            switch self {
            case .camino: 780
            case .route66: 3_940
            case .transSiberian: 9_289
            case .equator: 40_075
            case .moon: 384_400
            }
        }

        /// The longest one already covered, or the shortest one as a goal.
        static func fitting(_ distanceKm: Double) -> Yardstick {
            allCases.last { $0.km <= distanceKm } ?? .camino
        }
    }
}

enum YearRecapEngine {
    static let minimumTrips = 5

    /// The recap on offer: this year's in December, last year's in January, none otherwise.
    static func seasonYear(now: Date = Date(), calendar: Calendar = .current) -> Int? {
        let parts = calendar.dateComponents([.year, .month], from: now)
        guard let year = parts.year else { return nil }
        return switch parts.month {
        case 12: year
        case 1: year - 1
        default: nil
        }
    }

    /// Years worth a recap, newest first. The running year only joins in December.
    static func years(drives: [DriveRecord], now: Date = Date(), calendar: Calendar = .current) -> [Int] {
        let parts = calendar.dateComponents([.year, .month], from: now)
        guard let current = parts.year, let month = parts.month else { return [] }
        let last = month == 12 ? current : current - 1
        return Dictionary(grouping: drives) { calendar.component(.year, from: $0.startDate) }
            .filter { $0.key <= last && $0.value.count >= minimumTrips }
            .keys.sorted(by: >)
    }

    static func make(year: Int, drives allDrives: [DriveRecord], charges allCharges: [ChargeRecord], pricing: ChargePricing,
                     fuelPricePerLiter: Double, fuelLPer100km: Double, ratedWhPerKm: Double?,
                     now: Date = Date(), calendar: Calendar = .current) -> YearRecap? {
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(byAdding: .year, value: 1, to: start) else { return nil }
        let drives = allDrives.filter { $0.startDate >= start && $0.startDate < end && $0.distanceKm.isFinite && $0.distanceKm > 0 }
        guard drives.count >= minimumTrips else { return nil }
        let charges = allCharges.filter { $0.startDate >= start && $0.startDate < end }

        let distance = drives.reduce(0) { $0 + $1.distanceKm }
        var monthly = [Double](repeating: 0, count: 12)
        var weekdays: [Int: Int] = [:]
        var days: [Date: (km: Double, trips: Int)] = [:]
        var activeDays = Set<Int>()
        for drive in drives {
            monthly[calendar.component(.month, from: drive.startDate) - 1] += drive.distanceKm
            weekdays[calendar.component(.weekday, from: drive.startDate), default: 0] += 1
            let day = calendar.startOfDay(for: drive.startDate)
            let known = days[day] ?? (0, 0)
            days[day] = (known.km + drive.distanceKm, known.trips + 1)
            if let ordinal = calendar.ordinality(of: .day, in: .year, for: drive.startDate) { activeDays.insert(ordinal) }
        }
        let busiest = days.max { ($0.value.km, $1.key) < ($1.value.km, $0.key) }
        let route = FrequentRouteEngine.routes(drives: drives, costs: [:]).first

        let measured = drives.filter { FrequentRouteEngine.consumption(of: $0) != nil }
        let measuredKm = measured.reduce(0) { $0 + $1.distanceKm }
        let drivenKwh = measured.reduce(0) { $0 + (FrequentRouteEngine.consumption(of: $1) ?? 0) * $1.distanceKm / 1000 }
        let consumption = measuredKm > 0 ? drivenKwh / measuredKm * 1000 : nil

        let resolutions = charges.map { pricing.resolution(for: $0) }
        let cost = resolutions.reduce(0) { $0 + $1.cost }
        let charged = charges.reduce(0) { $0 + max(0, $1.energyAddedKwh.isFinite ? $1.energyAddedKwh : 0) }
        let fast = charges.filter(\.isFastCharger).reduce(0) { $0 + max(0, $1.energyAddedKwh.isFinite ? $1.energyAddedKwh : 0) }
        let liters = distance / 100 * max(0, fuelLPer100km)
        let fuelCost = liters * max(0, fuelPricePerLiter)
        // With charges missing from the record, the electricity would look nearly free.
        let chargesExplainDriving = drivenKwh > 0 && charged >= drivenKwh * 0.7
        let savings = chargesExplainDriving && fuelCost > cost
            ? YearRecap.Savings(fuelCost: fuelCost, electricityCost: cost) : nil

        func moment(_ drive: DriveRecord?, _ value: (DriveRecord) -> Double?) -> YearRecap.Moment? {
            guard let drive, let number = value(drive) else { return nil }
            return YearRecap.Moment(date: drive.startDate, value: number, distanceKm: drive.distanceKm)
        }
        let records = StatsEngine.superlatives(drives: drives, charges: charges)
        let withTemperature = drives.filter { $0.outsideTempAvg?.isFinite == true }

        return YearRecap(
            year: year, isComplete: now >= end, trips: drives.count, distanceKm: distance,
            drivingMinutes: drives.reduce(0) { $0 + max(0, $1.durationMin) },
            distanceChangePercent: change(distance: distance, year: year, start: start, end: min(now, end),
                                          drives: allDrives, calendar: calendar),
            monthlyKm: monthly, activeDays: activeDays,
            daysInYear: calendar.range(of: .day, in: .year, for: start)?.count ?? 365,
            favoriteWeekday: weekdays.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key,
            topRoute: route.map {
                YearRecap.Route(origin: $0.originName, destination: $0.destinationName, trips: $0.drives.count,
                                distanceKm: $0.drives.reduce(0) { $0 + $1.distanceKm })
            },
            averageConsumptionWhPerKm: consumption,
            chargeSessions: charges.count, chargedKwh: charged,
            fastChargeShare: charged > 0 ? fast / charged : 0,
            chargeCost: cost, costIsEstimated: resolutions.contains { $0.isEstimated }, savings: savings,
            co2AvoidedKg: StatsEngine.eco(drives: drives, fuelLPer100km: fuelLPer100km).co2AvoidedKg,
            longestTrip: moment(records.longestDrive) { $0.distanceKm },
            mostEfficientTrip: moment(records.mostEfficientDrive) { $0.consumptionWhPerKm },
            biggestCharge: records.biggestCharge.map { YearRecap.Moment(date: $0.startDate, value: $0.energyAddedKwh) },
            busiestDay: busiest.map { YearRecap.Day(date: $0.key, distanceKm: $0.value.km, trips: $0.value.trips) },
            coldestTrip: moment(withTemperature.min { ($0.outsideTempAvg ?? 0) < ($1.outsideTempAvg ?? 0) }) { $0.outsideTempAvg },
            hottestTrip: moment(withTemperature.max { ($0.outsideTempAvg ?? 0) < ($1.outsideTempAvg ?? 0) }) { $0.outsideTempAvg },
            personality: personality(drives: drives, topRouteTrips: route?.drives.count ?? 0, consumption: consumption,
                                     ratedWhPerKm: ratedWhPerKm, calendar: calendar))
    }

    /// Only when the previous year was recorded from its first weeks; otherwise "you drove twice
    /// as much" would just mean TeslaMate was installed in June.
    private static func change(distance: Double, year: Int, start: Date, end: Date,
                               drives: [DriveRecord], calendar: Calendar) -> Double? {
        guard let previousStart = calendar.date(byAdding: .year, value: -1, to: start),
              let previousEnd = calendar.date(byAdding: .year, value: -1, to: end),
              let deadline = calendar.date(byAdding: .day, value: 15, to: previousStart),
              let first = drives.map(\.startDate).min(), first < deadline else { return nil }
        let previous = drives.filter { $0.startDate >= previousStart && $0.startDate < previousEnd && $0.distanceKm.isFinite }
            .reduce(0) { $0 + $1.distanceKm }
        guard previous > 0 else { return nil }
        return (distance - previous) / previous * 100
    }

    /// Whichever trait stands out most over its own threshold.
    static func personality(drives: [DriveRecord], topRouteTrips: Int, consumption: Double?,
                            ratedWhPerKm: Double?, calendar: Calendar) -> YearRecap.Personality {
        guard !drives.isEmpty else { return .freeSpirit }
        let count = Double(drives.count)
        let hours = drives.map { calendar.component(.hour, from: $0.startDate) }
        let night = Double(hours.count { $0 >= 22 || $0 < 5 }) / count
        let early = Double(hours.count { (5..<8).contains($0) }) / count
        let average = drives.reduce(0) { $0 + $1.distanceKm } / count
        let places = Set(drives.compactMap { $0.endGeofence ?? $0.endAddress }.map { $0.lowercased() }).count
        var scores: [(YearRecap.Personality, Double)] = [
            (.nightOwl, night / 0.2),
            (.earlyBird, early / 0.3),
            (.longHauler, average / 45),
            (.explorer, places >= 12 ? Double(places) / count / 0.4 : 0),
            (.clockwork, Double(topRouteTrips) / count / 0.25)
        ]
        if let consumption, let ratedWhPerKm, consumption > 0, ratedWhPerKm > 0 {
            scores.append((.featherFoot, ratedWhPerKm / consumption))
        }
        guard let best = scores.max(by: { $0.1 < $1.1 }), best.1 >= 1 else { return .freeSpirit }
        return best.0
    }
}
