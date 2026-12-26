import XCTest
@testable import Tesstats

final class HourlyPricesTests: XCTestCase {
    private func madrid(_ text: String) -> Date {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = PVPC.calendar.timeZone
        format.dateFormat = "yyyy-MM-dd HH:mm"
        return format.date(from: text)!
    }

    private func prices(from start: Date, _ values: [Double]) -> [Int: Double] {
        let first = HourlyPrices.hour(of: start)
        return Dictionary(uniqueKeysWithValues: values.enumerated().map { (first + $0.offset, $0.element) })
    }

    private func charge(_ start: Date, minutes: Int, kwh: Double = 10, cost: Double? = nil, fast: Bool = false,
                        place: String = "Home") -> ChargeRecord {
        ChargeRecord(id: 1, startDate: start, endDate: start.addingTimeInterval(Double(minutes) * 60), address: place,
                     energyAddedKwh: kwh, durationMin: minutes, cost: cost, isFastCharger: fast)
    }

    func testDecodesOnlyThePVPCSeriesInEurosPerKwh() throws {
        let json = """
        {"data":{},"included":[
         {"type":"Precio mercado spot","id":"600","attributes":{"values":[{"value":125.1,"datetime":"2026-12-26T00:00:00.000+01:00"}]}},
         {"type":"PVPC","id":"1001","attributes":{"values":[
            {"value":181.03,"percentage":0.5,"datetime":"2026-12-26T00:00:00.000+01:00"},
            {"value":171.51,"percentage":0.5,"datetime":"2026-12-26T01:00:00.000+01:00"}]}}]}
        """
        let decoded = HourlyPrices(try PVPC.decode(Data(json.utf8)))
        XCTAssertEqual(decoded.byHour.count, 2)
        XCTAssertEqual(try XCTUnwrap(decoded.price(at: madrid("2026-12-26 00:30"))), 0.18103, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(decoded.price(at: madrid("2026-12-26 01:59"))), 0.17151, accuracy: 1e-9)
    }

    func testAveragesByTimeInEachHour() throws {
        let start = madrid("2026-12-01 01:00")
        let known = HourlyPrices(prices(from: start, [0.10, 0.20]))
        let session = DateInterval(start: start.addingTimeInterval(1800), duration: 3600 + 1800)
        XCTAssertEqual(try XCTUnwrap(known.average(for: session)), (0.10 * 0.5 + 0.20) / 1.5, accuracy: 1e-9)
    }

    func testAMissingHourGivesNoPriceAtAll() {
        let start = madrid("2026-12-01 01:00")
        let known = HourlyPrices(prices(from: start, [0.10]))
        XCTAssertNil(known.average(for: DateInterval(start: start, duration: 7200)))
        XCTAssertNotNil(known.average(for: DateInterval(start: start, duration: 3600)))
    }

    func testClockChangeDaysHave23And25Hours() {
        for (day, hours) in [("2026-03-29 00:00", 23), ("2026-10-25 00:00", 25), ("2026-12-26 00:00", 24)] {
            let start = madrid(day)
            let known = HourlyPrices(prices(from: start, Array(repeating: 0.1, count: 30)))
            XCTAssertEqual(known.slots(on: start).count, hours, day)
        }
    }

    func testCheapestWindowIsTheEarliestCheapestRun() throws {
        let start = madrid("2026-12-26 00:00")
        let slots = HourlyPrices(prices(from: start, [0.3, 0.1, 0.1, 0.3, 0.1, 0.1, 0.4])).slots(on: start)
        let window = try XCTUnwrap(HourlyPrices.cheapestWindow(in: slots, hours: 2))
        XCTAssertEqual(window.interval, DateInterval(start: madrid("2026-12-26 01:00"), duration: 7200))
        XCTAssertEqual(window.averagePrice, 0.1, accuracy: 1e-9)
        XCTAssertNil(HourlyPrices.cheapestWindow(in: slots, hours: 8))
    }

    func testPricingUsesPVPCOnlyWhereItApplies() {
        let start = madrid("2026-12-26 02:00")
        let pricing = ChargePricing(defaultPricePerKwh: 0.5, perLocation: ["Work": 0.05],
                                    hourly: HourlyPrices(prices(from: start, [0.10, 0.10])), hourlyTaxPercent: 20)
        let home = pricing.resolution(for: charge(start, minutes: 120))
        XCTAssertEqual(home.source, "pvpc")
        XCTAssertEqual(home.cost, 1.2, accuracy: 1e-9)
        XCTAssertEqual(pricing.resolution(for: charge(start, minutes: 120, cost: 3)).source, "recorded")
        XCTAssertEqual(pricing.resolution(for: charge(start, minutes: 120, place: "Work")).source, "location_override")
        XCTAssertEqual(pricing.resolution(for: charge(start, minutes: 30, fast: true)).source, "default_price")
        XCTAssertEqual(pricing.resolution(for: charge(start, minutes: 240)).source, "default_price")
    }

    func testOnlyEuroInstallationsUseIt() throws {
        var config = ServerConfig()
        XCTAssertFalse(config.usesPVPC)
        config.pvpcEnabled = true
        config.pvpcTaxPercent = 15
        XCTAssertTrue(config.usesPVPC)
        let restored = try JSONDecoder().decode(ServerConfig.self, from: JSONEncoder().encode(config))
        XCTAssertTrue(restored.pvpcEnabled)
        XCTAssertEqual(restored.effectivePVPCTaxPercent, 15)
        config.currencyCode = "USD"
        XCTAssertFalse(config.usesPVPC)
        XCTAssertNil(ChargePricing(config: config).hourly)
    }

    func testRequestCarriesDatesAndNothingElse() throws {
        let request = try XCTUnwrap(PVPCStore.request(from: madrid("2026-10-01 00:00"), through: madrid("2026-10-31 23:59")))
        XCTAssertEqual(request.url?.absoluteString,
                       "https://apidatos.ree.es/es/datos/mercados/precios-mercados-tiempo-real?start_date=2026-10-01T00:00&end_date=2026-10-31T23:59&time_trunc=hour")
        XCTAssertEqual(request.allHTTPHeaderFields, ["Accept": "application/json"])
    }

    func testMissingMonthsSkipKnownOldAndUnfinishedSessions() {
        let known = HourlyPrices(prices(from: madrid("2026-11-10 00:00"), Array(repeating: 0.1, count: 24)))
        func session(_ text: String) -> DateInterval { DateInterval(start: madrid(text), duration: 3600) }
        let months = PVPC.missingMonths(for: [session("2026-11-10 03:00"), session("2026-09-30 23:30"),
                                              session("2020-05-01 03:00"), session("2026-12-26 11:30")],
                                        prices: known, now: madrid("2026-12-26 12:00"))
        XCTAssertEqual(months, [madrid("2026-10-01 00:00"), madrid("2026-09-01 00:00")])
    }

    @MainActor
    func testBackfillDownloadsStoresAndSurvivesARelaunch() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pvpc-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let book = PVPCPriceBook(file: file)
        let store = PVPCStore(book: book) { from, _ in
            [HourlyPrices.hour(of: from): 0.1, HourlyPrices.hour(of: from) + 1: 0.1, HourlyPrices.hour(of: from) + 2: 0.1]
        }
        let start = madrid("2026-11-01 00:00")
        store.backfill(charges: [charge(start, minutes: 90)],
                       pricing: ChargePricing(defaultPricePerKwh: 1, hourly: book.prices), now: madrid("2026-12-26 12:00"))
        await store.waitForBackfill()
        XCTAssertEqual(store.revision, 1)
        XCTAssertEqual(PVPCPriceBook(file: file).prices.price(at: start), 0.1)
    }
}
