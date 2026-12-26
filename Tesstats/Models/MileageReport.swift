import Foundation

/// One month of trips priced at a fixed rate, ready to hand in. Distances are rounded to a
/// tenth and amounts to a cent *per row*, and the totals add up those rounded rows, so anyone
/// checking the document with a calculator gets the printed total.
struct MileageReport: Sendable, Equatable {
    struct Row: Identifiable, Sendable, Equatable {
        let id: Int
        let start: Date
        let end: Date?
        let origin: String
        let destination: String
        let distance: Decimal
        let amount: Decimal
    }

    let month: Date
    let rows: [Row]
    let rate: Decimal
    let totalDistance: Decimal
    let totalAmount: Decimal

    /// EUR default: the per-kilometre allowance exempt from income tax in Spain (since July
    /// 2023). Other currencies have no sensible default, so they start at zero.
    static func defaultRatePerKm(currency: String) -> Double {
        currency.uppercased() == "EUR" ? 0.26 : 0
    }

    static let kmPerMile = 1.609344

    static func make(drives: [DriveRecord], tags: [Int: TripTag], month: Date, filter: TripTagFilter,
                     ratePerKm: Double, imperial: Bool, calendar: Calendar = .current) -> MileageReport {
        let perUnit = imperial ? ratePerKm * kmPerMile : ratePerKm
        let rate = rounded(Decimal(perUnit.isFinite ? max(0, perUnit) : 0), scale: 4)
        let rows = drives
            .filter {
                $0.distanceKm.isFinite && $0.distanceKm > 0 && filter.matches(tags[$0.id])
                    && calendar.isDate($0.startDate, equalTo: month, toGranularity: .month)
            }
            .sorted { $0.startDate < $1.startDate }
            .map { drive -> Row in
                let distance = rounded(Decimal(imperial ? drive.distanceKm / kmPerMile : drive.distanceKm), scale: 1)
                return Row(id: drive.id, start: drive.startDate, end: drive.endDate,
                           origin: drive.originName, destination: drive.destinationName,
                           distance: distance, amount: rounded(distance * rate, scale: 2))
            }
        return MileageReport(month: month, rows: rows, rate: rate,
                             totalDistance: rows.reduce(0) { $0 + $1.distance },
                             totalAmount: rows.reduce(0) { $0 + $1.amount })
    }

    /// Months that have at least one trip, newest first.
    static func months(in drives: [DriveRecord], calendar: Calendar = .current) -> [Date] {
        Set(drives.compactMap { calendar.dateInterval(of: .month, for: $0.startDate)?.start }).sorted(by: >)
    }

    /// Splits the rows into pages. The last page keeps room for the totals and signature; when
    /// they do not fit, they move to a page of their own.
    static func pages(rowCount: Int, firstCapacity: Int, otherCapacity: Int, summaryRows: Int) -> [Range<Int>] {
        var pages: [Range<Int>] = []
        var next = 0
        repeat {
            let capacity = pages.isEmpty ? firstCapacity : otherCapacity
            let end = min(rowCount, next + capacity)
            pages.append(next..<end)
            next = end
        } while next < rowCount
        let lastCapacity = pages.count == 1 ? firstCapacity : otherCapacity
        if let last = pages.last, last.count > lastCapacity - summaryRows { pages.append(rowCount..<rowCount) }
        return pages
    }

    private static func rounded(_ value: Decimal, scale: Int) -> Decimal {
        var input = value, output = Decimal()
        NSDecimalRound(&output, &input, scale, .plain)
        return output
    }
}
