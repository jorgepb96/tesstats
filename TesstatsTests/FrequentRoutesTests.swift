import XCTest
@testable import Tesstats

/// Builds the minimum of a trip these tests care about.
func makeRouteDrive(id: Int, from: String? = "Home", to: String? = "Work", start: Date = Date(timeIntervalSince1970: 1_700_000_000),
                    km: Double = 10, minutes: Int = 20, wh: Double? = 150, temp: Double? = 15) -> DriveRecord {
    DriveRecord(id: id, startDate: start, endDate: start.addingTimeInterval(Double(minutes) * 60),
                startAddress: from, endAddress: to, startGeofence: nil, endGeofence: nil,
                distanceKm: km, durationMin: minutes, startBattery: nil, endBattery: nil,
                startUsableBattery: nil, endUsableBattery: nil, startRangeKm: nil, endRangeKm: nil,
                avgSpeedKmh: nil, maxSpeedKmh: nil, maxPowerKw: nil, minPowerKw: nil,
                outsideTempAvg: temp, insideTempAvg: nil, energyConsumedKwh: nil,
                startCoord: nil, endCoord: nil, path: [], consumptionWhPerKm: wh, elevationProfile: [])
}

final class FrequentRoutesTests: XCTestCase {
    private func costs(_ values: [Int: Double]) -> [Int: TripCost] {
        values.mapValues { TripCost(electricCost: $0, fuelEquivalentCost: 0, savings: 0, pricePerKwh: 0.1) }
    }

    func testGroupsByNameIgnoringCaseAccentsAndSpacesAndSeparatesDirections() {
        let drives = [
            makeRouteDrive(id: 1, from: "Jaén"), makeRouteDrive(id: 2, from: "jaen "), makeRouteDrive(id: 3, from: "JAÉN"),
            makeRouteDrive(id: 4, from: "Work", to: "Jaén"), makeRouteDrive(id: 5, from: "Work", to: "Jaén")
        ]
        let routes = FrequentRouteEngine.routes(drives: drives, costs: [:])
        XCTAssertEqual(routes.count, 1, "The return was only driven twice")
        XCTAssertEqual(routes[0].drives.count, 3)
    }

    func testSkipsRoundTripsUnknownEndsAndEmptyTrips() {
        XCTAssertNil(RouteKey(origin: "Home", destination: "home"))
        XCTAssertNil(RouteKey(origin: nil, destination: "Work"))
        XCTAssertNil(RouteKey(origin: "  ", destination: "Work"))
        let zero = (1...3).map { makeRouteDrive(id: $0, km: 0) }
        XCTAssertTrue(FrequentRouteEngine.routes(drives: zero, costs: [:]).isEmpty)
    }

    func testAveragesAndComparisonAgainstOtherTrips() throws {
        let drives = [
            makeRouteDrive(id: 1, minutes: 20, wh: 100), makeRouteDrive(id: 2, minutes: 20, wh: 100),
            makeRouteDrive(id: 3, minutes: 30, wh: 130)
        ]
        let route = try XCTUnwrap(FrequentRouteEngine.routes(drives: drives, costs: costs([1: 1, 2: 1, 3: 1.5])).first)
        XCTAssertEqual(try XCTUnwrap(route.averageConsumptionWhPerKm), 110, accuracy: 0.001)
        XCTAssertEqual(route.bestDrive?.consumptionWhPerKm, 100)

        // 130 against the other two (100), not against an average that includes itself.
        let comparison = try XCTUnwrap(route.comparison(for: drives[2]))
        XCTAssertEqual(try XCTUnwrap(comparison.consumption), 0.30, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(comparison.duration), 0.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(comparison.cost), 0.5, accuracy: 0.001)
        XCTAssertNil(comparison.consumptionForTemperature)
    }

    func testMissingEnergyLeavesConsumptionOut() throws {
        let drives = (1...3).map { makeRouteDrive(id: $0, wh: nil) }
        let route = try XCTUnwrap(FrequentRouteEngine.routes(drives: drives, costs: [:]).first)
        XCTAssertNil(route.averageConsumptionWhPerKm)
        XCTAssertNil(route.averageCost)
        XCTAssertNil(route.bestDrive)
        XCTAssertNil(route.comparison(for: drives[0])?.consumption)
    }

    func testTemperatureEffect() throws {
        // 2 Wh/km more for each degree colder.
        let drives = (0..<8).map { makeRouteDrive(id: $0, wh: 180 - Double($0) * 4, temp: Double($0) * 2) }
        let effect = try XCTUnwrap(FrequentRouteEngine.temperatureEffect(drives))
        XCTAssertEqual(effect.slopeWhPerKmPerDegree, -2, accuracy: 0.001)
        XCTAssertEqual(effect.expectedConsumption(atC: 0), 180, accuracy: 0.001)
        XCTAssertGreaterThan(effect.changePer10DegreesColder, 0)

        XCTAssertNil(FrequentRouteEngine.temperatureEffect(Array(drives.prefix(5))), "Too few trips")
        let sameTemperature = (0..<8).map { makeRouteDrive(id: $0, wh: 150 + Double($0), temp: 15) }
        XCTAssertNil(FrequentRouteEngine.temperatureEffect(sameTemperature))
        let noise = (0..<8).map { makeRouteDrive(id: $0, wh: [150, 170, 170, 150, 150, 170, 170, 150][$0], temp: Double($0) * 2) }
        XCTAssertNil(FrequentRouteEngine.temperatureEffect(noise))
    }
}

@MainActor
final class RouteTagRuleTests: XCTestCase {
    private let drives = (1...3).map { makeRouteDrive(id: $0) }
    private func route() throws -> FrequentRoute {
        try XCTUnwrap(FrequentRouteEngine.routes(drives: drives, costs: [:]).first)
    }
    private func makeStore() -> (TripTagStore, UserDefaults) {
        let defaults = UserDefaults(suiteName: "RouteRules-\(UUID().uuidString)")!
        let store = TripTagStore(defaults: defaults, key: "tags")
        store.scope(to: "server")
        return (store, defaults)
    }

    func testRuleTagsPastAndFutureTripsButKeepsManualTags() throws {
        let (store, _) = makeStore()
        store.setTag(.personal, for: 1)
        store.setRule(.work, for: try route(), drives: drives)
        XCTAssertEqual(store.tags, [1: .personal, 2: .work, 3: .work])

        store.applyRules(to: drives + [makeRouteDrive(id: 4), makeRouteDrive(id: 5, to: "Gym")])
        XCTAssertEqual(store.tag(for: 4), .work)
        XCTAssertNil(store.tag(for: 5))
    }

    func testChangingAndRemovingRuleOnlyTouchesItsOwnTags() throws {
        let (store, _) = makeStore()
        store.setTag(.work, for: 1)
        store.setRule(.work, for: try route(), drives: drives)
        store.setRule(.personal, for: try route(), drives: drives)
        XCTAssertEqual(store.tags, [1: .work, 2: .personal, 3: .personal])
        store.setRule(nil, for: try route(), drives: drives)
        XCTAssertEqual(store.tags, [1: .work])
    }

    func testTagRemovedByHandDoesNotComeBack() throws {
        let (store, _) = makeStore()
        store.setRule(.work, for: try route(), drives: drives)
        store.setTag(nil, for: 2)
        store.applyRules(to: drives)
        XCTAssertNil(store.tag(for: 2))
    }

    func testRulesPersistPerServerAndUnchangedLoadsDoNotPublish() throws {
        let (store, defaults) = makeStore()
        store.setRule(.work, for: try route(), drives: drives)
        let revision = store.revision
        store.applyRules(to: drives)
        XCTAssertEqual(store.revision, revision)

        let reloaded = TripTagStore(defaults: defaults, key: "tags")
        reloaded.scope(to: "server")
        XCTAssertEqual(reloaded.rule(for: try route().key), .work)
        reloaded.scope(to: "other")
        XCTAssertTrue(reloaded.rules.isEmpty)
        reloaded.clear()
        reloaded.scope(to: "server")
        XCTAssertTrue(reloaded.rules.isEmpty)
        XCTAssertTrue(reloaded.tags.isEmpty)
    }
}
