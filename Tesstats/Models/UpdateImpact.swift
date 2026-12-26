import Foundation

/// Consumption on one firmware version against the version before it, comparing like with like:
/// trips are matched by outside temperature and length, so a cold month is not blamed on the car.
struct UpdateImpact: Identifiable, Sendable, Equatable {
    enum Verdict: Equatable, Sendable {
        /// Too few comparable trips on one side.
        case notEnoughTrips
        /// Any difference is within what trips vary by on their own.
        case noClearChange
        case lower, higher
    }

    struct Side: Equatable, Sendable {
        var trips = 0
        var distanceKm = 0.0
        var consumptionWhPerKm: Double?
        var temperatureC: Double?
    }

    var id: Int { update.id }
    let update: SoftwareUpdate
    let previousVersion: String
    let before: Side
    let after: Side
    let verdict: Verdict
    /// Change in percent after matching conditions, and its margin of error.
    let changePercent: Double?
    let marginPercent: Double?
}

enum UpdateImpactEngine {
    static let minimumTripsPerSide = 15
    static let minimumKmPerSide = 150.0
    /// Each group of similar trips needs this many on both sides to be compared.
    static let minimumTripsPerGroup = 3
    /// The matched groups must cover at least this share of each side's distance.
    static let minimumCoverage = 0.5
    /// Smaller changes are not worth reporting even when they are measurable.
    static let minimumChangePercent = 2.0
    /// 99 %: with a dozen versions listed, 95 % would invent a change every other owner.
    static let confidence = 2.58
    static let maximumDays = 120.0

    private struct Group: Hashable { let temperature: Int; let length: Int }
    private struct Sample { let group: Group; let km: Double; let consumption: Double; let temperature: Double }

    /// Newest first, one entry per update that has a version before it.
    static func impacts(updates: [SoftwareUpdate], drives: [DriveRecord], now: Date = Date()) -> [UpdateImpact] {
        let ordered = updates.sorted { $0.startDate < $1.startDate }
        guard ordered.count > 1 else { return [] }
        return ordered.indices.dropFirst().map { index in
            let update = ordered[index], previous = ordered[index - 1]
            let installed = update.endDate ?? update.startDate
            let next = index + 1 < ordered.count ? ordered[index + 1].startDate : now
            let limit = maximumDays * 86_400
            let before = samples(drives, from: max(previous.endDate ?? previous.startDate, update.startDate.addingTimeInterval(-limit)),
                                 to: update.startDate)
            let after = samples(drives, from: installed, to: min(next, installed.addingTimeInterval(limit)))
            return compare(update: update, previousVersion: previous.version, before: before, after: after)
        }.reversed()
    }

    private static func samples(_ drives: [DriveRecord], from: Date, to: Date) -> [Sample] {
        guard from < to else { return [] }
        return drives.compactMap { drive in
            guard drive.startDate >= from, drive.startDate < to,
                  drive.distanceKm.isFinite, drive.distanceKm >= 2,
                  let consumption = drive.consumptionWhPerKm, consumption.isFinite, consumption > 0, consumption < 1000,
                  let temperature = drive.outsideTempAvg, temperature.isFinite else { return nil }
            let length = drive.distanceKm < 8 ? 0 : drive.distanceKm < 25 ? 1 : drive.distanceKm < 80 ? 2 : 3
            return Sample(group: Group(temperature: Int((temperature / 5).rounded(.down)), length: length),
                          km: drive.distanceKm, consumption: consumption, temperature: temperature)
        }
    }

    private static func side(_ samples: [Sample]) -> UpdateImpact.Side {
        let km = samples.reduce(0) { $0 + $1.km }
        guard km > 0 else { return UpdateImpact.Side() }
        return UpdateImpact.Side(trips: samples.count, distanceKm: km,
                                 consumptionWhPerKm: samples.reduce(0) { $0 + $1.consumption * $1.km } / km,
                                 temperatureC: samples.reduce(0) { $0 + $1.temperature * $1.km } / km)
    }

    /// Distance-weighted mean and the variance of that mean.
    private static func estimate(_ samples: [Sample]) -> (mean: Double, variance: Double, km: Double) {
        let km = samples.reduce(0) { $0 + $1.km }
        let mean = samples.reduce(0) { $0 + $1.consumption * $1.km } / km
        let n = Double(samples.count)
        let squares = samples.reduce(0) { $0 + pow($1.km / km * ($1.consumption - mean), 2) }
        return (mean, squares * n / (n - 1), km)
    }

    private static func compare(update: SoftwareUpdate, previousVersion: String,
                                before: [Sample], after: [Sample]) -> UpdateImpact {
        let beforeSide = side(before), afterSide = side(after)
        func result(_ verdict: UpdateImpact.Verdict, _ change: Double? = nil, _ margin: Double? = nil) -> UpdateImpact {
            UpdateImpact(update: update, previousVersion: previousVersion, before: beforeSide, after: afterSide,
                         verdict: verdict, changePercent: change, marginPercent: margin)
        }
        guard min(beforeSide.trips, afterSide.trips) >= minimumTripsPerSide,
              min(beforeSide.distanceKm, afterSide.distanceKm) >= minimumKmPerSide else { return result(.notEnoughTrips) }

        let beforeGroups = Dictionary(grouping: before, by: \.group)
        let afterGroups = Dictionary(grouping: after, by: \.group)
        var weights = 0.0, difference = 0.0, reference = 0.0, variance = 0.0
        var matchedBefore = 0.0, matchedAfter = 0.0
        for (group, old) in beforeGroups {
            guard let new = afterGroups[group], min(old.count, new.count) >= minimumTripsPerGroup else { continue }
            let a = estimate(old), b = estimate(new)
            // Groups with plenty of distance on both sides count the most.
            let weight = a.km * b.km / (a.km + b.km)
            weights += weight
            difference += weight * (b.mean - a.mean)
            reference += weight * a.mean
            variance += weight * weight * (a.variance + b.variance)
            matchedBefore += a.km
            matchedAfter += b.km
        }
        guard weights > 0, reference > 0,
              matchedBefore / beforeSide.distanceKm >= minimumCoverage,
              matchedAfter / afterSide.distanceKm >= minimumCoverage else { return result(.notEnoughTrips) }
        let change = difference / reference * 100
        let margin = confidence * variance.squareRoot() / reference * 100
        guard abs(change) > margin, abs(change) >= minimumChangePercent else { return result(.noClearChange, change, margin) }
        return result(change < 0 ? .lower : .higher, change, margin)
    }
}
