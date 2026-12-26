import Foundation

/// Hour-by-hour electricity prices in €/kWh, before tax. A class so that comparing two pricing
/// setups is an identity check, not a walk over years of hours.
final class HourlyPrices: Sendable, Equatable {
    /// Keyed by whole hours since 1970. Spanish time is always a whole number of hours from UTC,
    /// so the 23- and 25-hour days need no special case.
    let byHour: [Int: Double]

    init(_ byHour: [Int: Double] = [:]) { self.byHour = byHour }

    static func == (lhs: HourlyPrices, rhs: HourlyPrices) -> Bool { lhs === rhs }

    static func hour(of date: Date) -> Int { Int((date.timeIntervalSince1970 / 3600).rounded(.down)) }
    static func date(ofHour hour: Int) -> Date { Date(timeIntervalSince1970: Double(hour) * 3600) }

    func price(at date: Date) -> Double? { byHour[Self.hour(of: date)] }

    /// Time-weighted price of a session, or nil when any hour is unknown: half a price would
    /// look like a real one.
    func average(for interval: DateInterval) -> Double? {
        guard interval.duration.isFinite, interval.duration <= 7 * 86_400 else { return nil }
        guard interval.duration > 0 else { return price(at: interval.start) }
        var cursor = interval.start
        var weighted = 0.0
        while cursor < interval.end {
            let hour = Self.hour(of: cursor)
            guard let price = byHour[hour] else { return nil }
            let next = min(interval.end, Self.date(ofHour: hour + 1))
            weighted += price * next.timeIntervalSince(cursor)
            cursor = next
        }
        return weighted / interval.duration
    }

    func merging(_ other: [Int: Double]) -> HourlyPrices {
        HourlyPrices(byHour.merging(other) { _, new in new })
    }

    struct Slot: Identifiable, Equatable, Sendable {
        var id: Date { start }
        let start: Date
        let price: Double
        var end: Date { start.addingTimeInterval(3600) }
    }

    /// The known hours of one market day, in order.
    func slots(on day: Date) -> [Slot] {
        guard let interval = PVPC.calendar.dateInterval(of: .day, for: day) else { return [] }
        return (Self.hour(of: interval.start)..<Self.hour(of: interval.end)).compactMap { hour in
            byHour[hour].map { Slot(start: Self.date(ofHour: hour), price: $0) }
        }
    }

    struct Window: Equatable, Sendable {
        let interval: DateInterval
        let averagePrice: Double
    }

    /// Cheapest run of `hours` consecutive hours; the earliest one when several tie.
    static func cheapestWindow(in slots: [Slot], hours: Int) -> Window? {
        guard hours > 0, slots.count >= hours else { return nil }
        var best: Window?
        for first in 0...(slots.count - hours) {
            let run = slots[first..<(first + hours)]
            guard let start = run.first?.start, let end = run.last?.end,
                  end.timeIntervalSince(start) == Double(hours) * 3600 else { continue }
            let average = run.reduce(0) { $0 + $1.price } / Double(hours)
            if average < (best?.averagePrice ?? .infinity) - 1e-9 {
                best = Window(interval: DateInterval(start: start, end: end), averagePrice: average)
            }
        }
        return best
    }
}

/// Spain's regulated hourly tariff (PVPC 2.0TD).
enum PVPC {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid") ?? .current
        return calendar
    }()

    /// The current tariff started on 1 June 2021; the public data has nothing before it.
    static let firstDay = calendar.date(from: DateComponents(year: 2021, month: 6, day: 1)) ?? .distantPast
    /// Tomorrow's prices are published in the evening.
    static let publicationHour = 20

    /// Electricity tax (5.11 %) and then VAT (21 %), as one percentage over the energy price.
    static let defaultTaxPercent = 27.2

    /// Months (as their first day) that still lack some hour needed by a session, newest first.
    static func missingMonths(for intervals: [DateInterval], prices: HourlyPrices, now: Date) -> [Date] {
        var months = Set<Date>()
        for interval in intervals where interval.start >= firstDay && interval.end <= now && interval.duration <= 7 * 86_400 {
            var hour = HourlyPrices.hour(of: interval.start)
            let last = HourlyPrices.hour(of: interval.end)
            while hour <= last {
                let date = HourlyPrices.date(ofHour: hour)
                if prices.byHour[hour] == nil, let month = calendar.dateInterval(of: .month, for: date)?.start {
                    months.insert(month)
                }
                hour += 1
            }
        }
        return months.sorted(by: >)
    }

    // MARK: Decoding

    private struct Response: Decodable {
        struct Series: Decodable {
            struct Attributes: Decodable { let values: [Value] }
            struct Value: Decodable { let value: Double; let datetime: String }
            let id: String
            let attributes: Attributes
        }
        let included: [Series]
    }

    /// Red Eléctrica reports €/MWh with the local UTC offset. Series 1001 is the PVPC; the other
    /// one is the wholesale market, which is not what anyone pays.
    static func decode(_ data: Data) throws -> [Int: Double] {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard let series = response.included.first(where: { $0.id == "1001" }) else { return [:] }
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        var result: [Int: Double] = [:]
        for entry in series.attributes.values where entry.value.isFinite {
            guard let date = try? format.parse(entry.datetime) else { continue }
            result[HourlyPrices.hour(of: date)] = entry.value / 1000
        }
        return result
    }

    // MARK: Demo

    /// Invented but plausible: cheap at midday and before dawn, dear in the evening.
    static func demoPrices(now: Date = Date()) -> HourlyPrices {
        let shape = [0.125, 0.112, 0.104, 0.099, 0.098, 0.104, 0.122, 0.148, 0.171, 0.163, 0.158, 0.131,
                     0.108, 0.094, 0.071, 0.066, 0.074, 0.109, 0.182, 0.214, 0.228, 0.206, 0.151, 0.136]
        let end = HourlyPrices.hour(of: now) + 48
        var prices: [Int: Double] = [:]
        for hour in (end - 24 * 430)..<end {
            let date = HourlyPrices.date(ofHour: hour)
            let index = calendar.component(.hour, from: date)
            let day = Double(calendar.ordinality(of: .day, in: .era, for: date) ?? 0)
            prices[hour] = shape[index] * (1 + 0.18 * sin(day * 1.7))
        }
        return HourlyPrices(prices)
    }
}
