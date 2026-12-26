import XCTest
import PDFKit
@testable import Tesstats

final class MileageReportTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return c
    }
    private func date(_ month: Int, _ day: Int, _ hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    func testFiltersByMonthAndTagInOrder() {
        let drives = [
            makeRouteDrive(id: 1, start: date(3, 20)), makeRouteDrive(id: 2, start: date(3, 1, 0)),
            makeRouteDrive(id: 3, start: date(4, 1, 0)), makeRouteDrive(id: 4, start: date(3, 5))
        ]
        let report = MileageReport.make(drives: drives, tags: [1: .work, 2: .work, 3: .work, 4: .personal],
                                        month: date(3, 10), filter: .work, ratePerKm: 0.26, imperial: false, calendar: calendar)
        XCTAssertEqual(report.rows.map(\.id), [2, 1])
        XCTAssertEqual(MileageReport.months(in: drives, calendar: calendar).count, 2)
    }

    func testTotalsAreTheSumOfThePrintedRows() {
        let drives = (1...3).map { makeRouteDrive(id: $0, start: date(3, $0), km: 10.04) }
        let report = MileageReport.make(drives: drives, tags: [:], month: date(3, 1), filter: .all,
                                        ratePerKm: 0.255, imperial: false, calendar: calendar)
        // 10.0 km × 0.255 = 2.55 on every row.
        XCTAssertEqual(report.rows[0].amount, Decimal(string: "2.55"))
        XCTAssertEqual(report.totalDistance, 30)
        XCTAssertEqual(report.totalAmount, Decimal(string: "7.65"))
    }

    func testImperialUsesMilesAndRatePerMile() {
        let report = MileageReport.make(drives: [makeRouteDrive(id: 1, start: date(3, 1), km: 16.09344)], tags: [:],
                                        month: date(3, 1), filter: .all, ratePerKm: 0.7 / MileageReport.kmPerMile,
                                        imperial: true, calendar: calendar)
        XCTAssertEqual(report.rate, Decimal(string: "0.7"))
        XCTAssertEqual(report.totalDistance, 10)
        XCTAssertEqual(report.totalAmount, 7)
    }

    func testInvalidRateNeverProducesAnAmount() {
        for rate in [Double.nan, .infinity, -1] {
            let report = MileageReport.make(drives: [makeRouteDrive(id: 1, start: date(3, 1))], tags: [:],
                                            month: date(3, 1), filter: .all, ratePerKm: rate, imperial: false, calendar: calendar)
            XCTAssertEqual(report.totalAmount, 0)
        }
    }

    func testPaginationKeepsEveryRowAndRoomForTotals() {
        for count in 0...120 {
            let pages = MileageReport.pages(rowCount: count, firstCapacity: 21, otherCapacity: 31, summaryRows: 6)
            XCTAssertEqual(pages.flatMap { Array($0) }, Array(0..<count))
            XCTAssertLessThanOrEqual(pages[0].count, 21)
            XCTAssertLessThanOrEqual(pages.last!.count, pages.count == 1 ? 15 : 25)
        }
    }

    @MainActor
    func testPDFHasEveryPageWithReadableText() throws {
        let start = date(3, 1)
        let drives = (0..<60).map { makeRouteDrive(id: $0, start: start.addingTimeInterval(Double($0) * 36_000)) }
        let report = MileageReport.make(drives: drives, tags: [:], month: start, filter: .all,
                                        ratePerKm: 0.26, imperial: false, calendar: calendar)
        XCTAssertEqual(report.rows.count, 60)
        let header = MileageReportHeader(driver: "Ada Test", vehicle: "Tesla", plate: "1234 ABC", vin: "", tag: "All",
                                         currency: "EUR", distanceUnit: "km", locale: Locale(identifier: "en"))
        let url = try XCTUnwrap(MileageReportPDF.write(report: report, header: header))
        let document = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(document.pageCount, MileageReportPDF.pages(for: report).count)
        XCTAssertEqual(document.page(at: 0)?.bounds(for: .mediaBox).size, MileageReportPDF.pageSize)
        let text = document.string ?? ""
        XCTAssertTrue(text.contains("1234 ABC"), text)
        XCTAssertTrue(text.contains("156.00"), "60 trips × 2.60")
    }

    func testSettingsSurviveOlderConfigurations() throws {
        let old = try JSONDecoder().decode(ServerConfig.self, from: Data("{}".utf8))
        XCTAssertEqual(old.effectiveMileageRatePerKm, 0.26)
        var config = ServerConfig()
        config.currencyCode = "USD"
        XCTAssertEqual(config.effectiveMileageRatePerKm, 0)
        config.mileageRatePerKm = 0.4
        config.mileagePlate = "1234 ABC"
        let copy = try JSONDecoder().decode(ServerConfig.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(copy, config)
    }
}
