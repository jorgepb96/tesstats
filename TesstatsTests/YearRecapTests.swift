import XCTest
@testable import Tesstats

final class YearRecapTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return calendar
    }()
    private let pricing = ChargePricing(defaultPricePerKwh: 0.10)

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func drive(_ id: Int, _ start: Date, km: Double = 100, temperature: Double = 15, to: String = "Work") -> DriveRecord {
        DriveRecord(id: id, startDate: start, startAddress: "Home", endAddress: to, distanceKm: km, durationMin: 60,
                    outsideTempAvg: temperature, path: [], consumptionWhPerKm: 150, elevationProfile: [])
    }

    private func charge(_ id: Int, _ start: Date, kwh: Double) -> ChargeRecord {
        ChargeRecord(id: id, startDate: start, energyAddedKwh: kwh, durationMin: 60, isFastCharger: false)
    }

    private func recap(_ year: Int, _ drives: [DriveRecord], _ charges: [ChargeRecord] = [], now: Date) -> YearRecap? {
        YearRecapEngine.make(year: year, drives: drives, charges: charges, pricing: pricing, fuelPricePerLiter: 1.5,
                             fuelLPer100km: 6, ratedWhPerKm: nil, now: now, calendar: calendar)
    }

    func testSeasonIsDecemberAndJanuary() {
        XCTAssertEqual(YearRecapEngine.seasonYear(now: date(2026, 12, 1), calendar: calendar), 2026)
        XCTAssertEqual(YearRecapEngine.seasonYear(now: date(2027, 1, 31, 23), calendar: calendar), 2026)
        XCTAssertNil(YearRecapEngine.seasonYear(now: date(2027, 2, 1), calendar: calendar))
        XCTAssertNil(YearRecapEngine.seasonYear(now: date(2026, 11, 30, 23), calendar: calendar))
    }

    func testRunningYearJoinsTheListInDecember() {
        let drives = (0..<6).flatMap { [drive($0, date(2025, 3, 1 + $0)), drive(100 + $0, date(2026, 3, 1 + $0))] }
            + [drive(500, date(2024, 5, 1))]
        XCTAssertEqual(YearRecapEngine.years(drives: drives, now: date(2026, 7, 1), calendar: calendar), [2025])
        XCTAssertEqual(YearRecapEngine.years(drives: drives, now: date(2026, 12, 1), calendar: calendar), [2026, 2025])
    }

    func testTotalsStayInsideTheYear() throws {
        let drives = [drive(1, date(2025, 12, 31, 23)), drive(2, date(2027, 1, 1, 0))]
            + (0..<10).map { drive(10 + $0, date(2026, 5, 1 + $0 / 2), km: 100, temperature: Double($0)) }
        let result = try XCTUnwrap(recap(2026, drives, [charge(1, date(2026, 5, 1), kwh: 150), charge(2, date(2025, 5, 1), kwh: 99)],
                                         now: date(2027, 1, 3)))
        XCTAssertTrue(result.isComplete)
        XCTAssertEqual(result.trips, 10)
        XCTAssertEqual(result.distanceKm, 1000, accuracy: 1e-6)
        XCTAssertEqual(result.activeDays, Set(121...125))
        XCTAssertEqual(result.topMonth, 4)
        XCTAssertEqual(result.topRoute?.trips, 10)
        XCTAssertEqual(result.chargedKwh, 150, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(result.savings).amount, 90 - 15, accuracy: 1e-6)
        XCTAssertEqual(result.coldestTrip?.value, 0)
        XCTAssertEqual(result.hottestTrip?.value, 9)
        XCTAssertNil(result.distanceChangePercent)
    }

    func testSavingsNeedTheChargesToBeRecorded() throws {
        let drives = (0..<10).map { drive($0, date(2026, 5, 1 + $0)) }
        XCTAssertNil(try XCTUnwrap(recap(2026, drives, [charge(1, date(2026, 5, 1), kwh: 40)], now: date(2027, 1, 3))).savings)
    }

    func testRunningYearIsComparedWithTheSameDates() throws {
        let drives = (0..<10).map { drive($0, date(2025, 1, 5 + $0)) }
            + [drive(50, date(2025, 12, 28), km: 5000)]
            + (0..<12).map { drive(100 + $0, date(2026, 6, 1 + $0)) }
        let result = try XCTUnwrap(recap(2026, drives, now: date(2026, 12, 20)))
        XCTAssertFalse(result.isComplete)
        XCTAssertEqual(try XCTUnwrap(result.distanceChangePercent), 20, accuracy: 1e-6)
    }

    func testTooFewTripsMakeNoRecap() {
        XCTAssertNil(recap(2026, (0..<4).map { drive($0, date(2026, 5, 1 + $0)) }, now: date(2027, 1, 3)))
    }

    func testPersonalities() {
        func kind(_ drives: [DriveRecord], route: Int = 0) -> YearRecap.Personality {
            YearRecapEngine.personality(drives: drives, topRouteTrips: route, consumption: nil, ratedWhPerKm: nil, calendar: calendar)
        }
        XCTAssertEqual(kind((0..<20).map { drive($0, date(2026, 5, 1 + $0, 23), km: 10) }), .nightOwl)
        XCTAssertEqual(kind((0..<20).map { drive($0, date(2026, 5, 1 + $0, 6), km: 10) }), .earlyBird)
        XCTAssertEqual(kind((0..<20).map { drive($0, date(2026, 5, 1 + $0), km: 200) }), .longHauler)
        XCTAssertEqual(kind((0..<20).map { drive($0, date(2026, 5, 1 + $0), km: 10, to: "Place \($0)") }), .explorer)
        XCTAssertEqual(kind((0..<20).map { drive($0, date(2026, 5, 1 + $0), km: 10) }, route: 15), .clockwork)
        XCTAssertEqual(kind((0..<20).map { drive($0, date(2026, 5, 1 + $0), km: 10) }), .freeSpirit)
    }

    func testYardstickIsTheLongestOneCovered() {
        XCTAssertEqual(YearRecap.Yardstick.fitting(300), .camino)
        XCTAssertEqual(YearRecap.Yardstick.fitting(5_000), .route66)
        XCTAssertEqual(YearRecap.Yardstick.fitting(41_000), .equator)
    }

    @MainActor
    func testClosingTheReminderIsRememberedPerCarAndYear() throws {
        let suite = "recap-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let car = YearRecapCar(source: "a", carID: 1)
        let store = YearRecapStore(defaults: defaults)
        store.markSeen(2026, car: car)
        XCTAssertFalse(store.isDismissed(2026, car: car))
        store.dismiss(2026, car: car)
        let relaunched = YearRecapStore(defaults: defaults)
        XCTAssertTrue(relaunched.isSeen(2026, car: car))
        XCTAssertTrue(relaunched.isDismissed(2026, car: car))
        XCTAssertFalse(relaunched.isDismissed(2027, car: car))
        XCTAssertFalse(relaunched.isDismissed(2026, car: YearRecapCar(source: "a", carID: 2)))
    }

    /// Every slide must render to a full-size picture; the attachments are for looking at them.
    @MainActor
    func testEverySlideSharesAsAPicture() throws {
        LanguageManager.apply("es")
        defer { LanguageManager.apply("") }
        let now = Date()
        let year = Calendar.current.component(.year, from: now)
        let recap = try XCTUnwrap(YearRecapEngine.make(
            year: Calendar.current.component(.month, from: now) > 6 ? year : year - 1,
            drives: DemoDataProvider.drives(), charges: DemoDataProvider.charges(), pricing: ChargePricing(defaultPricePerKwh: 0.12),
            fuelPricePerLiter: 1.7, fuelLPer100km: 7, ratedWhPerKm: 152, now: now))
        var config = ServerConfig.demo
        config.languageCode = "es"
        for slide in RecapSlide.slides(for: recap) {
            let data = try XCTUnwrap(RecapShareCard(slide: slide, recap: recap, units: Units(config: config)).png())
            #if canImport(UIKit)
            let image = try XCTUnwrap(UIImage(data: data))
            XCTAssertEqual(image.size.width * image.scale, 1080, accuracy: 1)
            #endif
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "recap-\(slide.rawValue)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
