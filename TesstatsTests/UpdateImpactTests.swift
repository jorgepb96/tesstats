import XCTest
@testable import Tesstats

final class UpdateImpactTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_780_000_000)
    private var updates: [SoftwareUpdate] {
        [SoftwareUpdate(id: 1, version: "A", startDate: start), SoftwareUpdate(id: 2, version: "B", startDate: day(40))]
    }
    private func day(_ value: Double) -> Date { start.addingTimeInterval(value * 86_400) }

    private func trips(from first: Double, count: Int = 40, temperature: (Int) -> Double,
                       consumption: (Int, Double) -> Double) -> [DriveRecord] {
        (0..<count).map { index in
            let degrees = temperature(index)
            return DriveRecord(id: Int(first) * 1000 + index, startDate: day(first + 0.5 + Double(index) * 0.9), distanceKm: 12,
                               durationMin: 20, outsideTempAvg: degrees, path: [],
                               consumptionWhPerKm: consumption(index, degrees), elevationProfile: [])
        }
    }

    private func impact(_ drives: [DriveRecord]) throws -> UpdateImpact {
        try XCTUnwrap(UpdateImpactEngine.impacts(updates: updates, drives: drives, now: day(80)).first)
    }

    /// Noise that averages out inside every group of similar trips.
    private func noise(_ index: Int) -> Double { [-6, 0, 6][index % 3] }

    func testFindsARealChangeInTheSameConditions() throws {
        let before = trips(from: 0, temperature: { _ in 12 }) { index, _ in 160 + self.noise(index) }
        let after = trips(from: 40, temperature: { _ in 12 }) { index, _ in 144 + self.noise(index) }
        let result = try impact(before + after)
        XCTAssertEqual(result.verdict, .lower)
        XCTAssertEqual(try XCTUnwrap(result.changePercent), -10, accuracy: 0.5)
        XCTAssertEqual(result.previousVersion, "A")
    }

    func testColderWeatherAloneIsNotBlamedOnTheUpdate() throws {
        // Consumption depends only on temperature, and the second period is mostly colder.
        func law(_ index: Int, _ degrees: Double) -> Double { 200 - degrees * 3 + noise(index / 2) }
        let before = trips(from: 0, temperature: { $0.isMultiple(of: 4) ? 7 : 17 }, consumption: law)
        let after = trips(from: 40, temperature: { $0.isMultiple(of: 4) ? 17 : 7 }, consumption: law)
        let result = try impact(before + after)
        let raw = try XCTUnwrap(result.after.consumptionWhPerKm) / XCTUnwrap(result.before.consumptionWhPerKm)
        XCTAssertGreaterThan(raw, 1.05)
        XCTAssertEqual(result.verdict, .noClearChange)
    }

    func testDisjointConditionsOrFewTripsGiveNoVerdict() throws {
        let warm = trips(from: 0, temperature: { _ in 27 }) { _, _ in 140 }
        let cold = trips(from: 40, temperature: { _ in 2 }) { _, _ in 200 }
        XCTAssertEqual(try impact(warm + cold).verdict, .notEnoughTrips)
        let few = trips(from: 40, count: 6, temperature: { _ in 27 }) { _, _ in 100 }
        XCTAssertEqual(try impact(warm + few).verdict, .notEnoughTrips)
        XCTAssertNil(try impact(warm + few).changePercent)
    }

    func testTheFirstKnownVersionHasNothingToCompareWith() {
        XCTAssertEqual(UpdateImpactEngine.impacts(updates: updates, drives: [], now: day(80)).map(\.update.version), ["B"])
        XCTAssertTrue(UpdateImpactEngine.impacts(updates: [updates[0]], drives: []).isEmpty)
    }
}
