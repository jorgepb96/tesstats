import Foundation

/// Identifies a route by the names of its two ends. TeslaMateApi's trip list carries no
/// coordinates, so names (geofence, or address when there is none) are the only signal that
/// exists for every trip. Outbound and return are different routes on purpose.
struct RouteKey: Hashable, Codable, Sendable {
    let origin: String
    let destination: String

    /// Nil when an end is unknown, or when both ends are the same place: a round trip can be
    /// any length, so averaging those together would mean nothing.
    init?(origin: String?, destination: String?) {
        guard let origin = Self.normalized(origin), let destination = Self.normalized(destination),
              origin != destination else { return nil }
        self.origin = origin
        self.destination = destination
    }

    init?(drive: DriveRecord) {
        self.init(origin: drive.startGeofence ?? drive.startAddress,
                  destination: drive.endGeofence ?? drive.endAddress)
    }

    private static func normalized(_ name: String?) -> String? {
        guard let name else { return nil }
        let folded = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return folded.isEmpty ? nil : folded
    }
}

/// Linear fit of consumption against outside temperature for one route.
struct RouteTemperatureEffect: Sendable, Equatable {
    var slopeWhPerKmPerDegree: Double
    var meanTemperatureC: Double
    var meanConsumptionWhPerKm: Double

    func expectedConsumption(atC temperature: Double) -> Double {
        meanConsumptionWhPerKm + slopeWhPerKmPerDegree * (temperature - meanTemperatureC)
    }

    /// Extra consumption for every 10 °C colder, as a fraction of the average.
    var changePer10DegreesColder: Double { -slopeWhPerKmPerDegree * 10 / meanConsumptionWhPerKm }
}

/// One trip against the other trips on its route. Values are fractions: -0.08 is 8 % less.
struct RouteComparison: Sendable, Equatable {
    var consumption: Double?
    var duration: Double?
    var cost: Double?
    /// Consumption against what the route's own temperature trend predicts for that day.
    var consumptionForTemperature: Double?
}

struct FrequentRoute: Identifiable, Sendable {
    var id: RouteKey { key }
    let key: RouteKey
    let originName: String
    let destinationName: String
    /// Newest first.
    let drives: [DriveRecord]
    let costs: [Int: Double]
    let averageDistanceKm: Double
    let averageDurationMin: Double?
    let averageConsumptionWhPerKm: Double?
    let averageCost: Double?
    /// The trip with the lowest measured consumption.
    let bestDrive: DriveRecord?
    let temperatureEffect: RouteTemperatureEffect?

    /// Compares against the *other* trips, so a trip never dilutes its own difference.
    func comparison(for drive: DriveRecord) -> RouteComparison? {
        let others = drives.filter { $0.id != drive.id }
        guard others.count >= FrequentRouteEngine.minimumTrips - 1 else { return nil }
        let own = FrequentRouteEngine.consumption(of: drive)
        let expected = drive.outsideTempAvg.flatMap { temperatureEffect?.expectedConsumption(atC: $0) }
        let result = RouteComparison(
            consumption: Self.change(own, TripCostEngine.averageConsumptionWhPerKm(for: others)),
            duration: Self.change(drive.durationMin > 0 ? Double(drive.durationMin) : nil,
                                  FrequentRouteEngine.averageDuration(others)),
            cost: Self.change(costs[drive.id], FrequentRouteEngine.average(others.compactMap { costs[$0.id] })),
            consumptionForTemperature: Self.change(own, expected))
        return result == RouteComparison() ? nil : result
    }

    private static func change(_ value: Double?, _ reference: Double?) -> Double? {
        guard let value, let reference, value.isFinite, reference.isFinite, reference > 0 else { return nil }
        return value / reference - 1
    }
}

enum FrequentRouteEngine {
    static let minimumTrips = 3
    /// Below these a temperature trend would mostly be noise, so none is reported.
    static let minimumTemperatureSamples = 6
    static let minimumTemperatureSpreadC = 5.0
    static let minimumRSquared = 0.2

    /// Routes driven at least `minimumTrips` times, most frequent first.
    static func routes(drives: [DriveRecord], costs: [Int: TripCost]) -> [FrequentRoute] {
        var groups: [RouteKey: [DriveRecord]] = [:]
        for drive in drives where drive.distanceKm.isFinite && drive.distanceKm > 0 {
            guard let key = RouteKey(drive: drive) else { continue }
            groups[key, default: []].append(drive)
        }
        return groups.compactMap { key, group -> FrequentRoute? in
            guard group.count >= minimumTrips else { return nil }
            let sorted = group.sorted { $0.startDate > $1.startDate }
            let routeCosts = Dictionary(uniqueKeysWithValues: Set(sorted.map(\.id)).compactMap { id in
                costs[id].map { (id, $0.electricCost) }
            })
            return FrequentRoute(
                key: key,
                originName: sorted[0].originName,
                destinationName: sorted[0].destinationName,
                drives: sorted,
                costs: routeCosts,
                averageDistanceKm: sorted.reduce(0) { $0 + $1.distanceKm } / Double(sorted.count),
                averageDurationMin: averageDuration(sorted),
                averageConsumptionWhPerKm: TripCostEngine.averageConsumptionWhPerKm(for: sorted),
                averageCost: average(sorted.compactMap { routeCosts[$0.id] }),
                bestDrive: sorted.filter { consumption(of: $0) != nil }
                    .min { (consumption(of: $0) ?? 0) < (consumption(of: $1) ?? 0) },
                temperatureEffect: temperatureEffect(sorted))
        }
        .sorted {
            $0.drives.count != $1.drives.count
                ? $0.drives.count > $1.drives.count
                : $0.drives[0].startDate > $1.drives[0].startDate
        }
    }

    static func consumption(of drive: DriveRecord) -> Double? {
        TripCostEngine.averageConsumptionWhPerKm(for: [drive])
    }

    static func averageDuration(_ drives: [DriveRecord]) -> Double? {
        average(drives.filter { $0.durationMin > 0 }.map { Double($0.durationMin) })
    }

    static func average(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    static func temperatureEffect(_ drives: [DriveRecord]) -> RouteTemperatureEffect? {
        let points = drives.compactMap { drive -> (t: Double, c: Double)? in
            guard let t = drive.outsideTempAvg, t.isFinite, let c = consumption(of: drive) else { return nil }
            return (t, c)
        }
        guard points.count >= minimumTemperatureSamples,
              let low = points.map(\.t).min(), let high = points.map(\.t).max(),
              high - low >= minimumTemperatureSpreadC else { return nil }
        let n = Double(points.count)
        let meanT = points.reduce(0) { $0 + $1.t } / n
        let meanC = points.reduce(0) { $0 + $1.c } / n
        let covariance = points.reduce(0) { $0 + ($1.t - meanT) * ($1.c - meanC) }
        let varianceT = points.reduce(0) { $0 + pow($1.t - meanT, 2) }
        let varianceC = points.reduce(0) { $0 + pow($1.c - meanC, 2) }
        guard varianceT > 0, varianceC > 0, meanC > 0,
              covariance * covariance / (varianceT * varianceC) >= minimumRSquared else { return nil }
        return RouteTemperatureEffect(slopeWhPerKmPerDegree: covariance / varianceT,
                                      meanTemperatureC: meanT, meanConsumptionWhPerKm: meanC)
    }
}
