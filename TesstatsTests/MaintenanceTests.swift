import XCTest
@testable import Tesstats

final class MaintenanceItemTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return c
    }()
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
    private func item(dueKm: Double? = nil, dueDate: Date? = nil, everyKm: Double? = nil, everyMonths: Int? = nil) -> MaintenanceItem {
        MaintenanceItem(source: "s", carID: 1, kind: .other, dueKm: dueKm, dueDate: dueDate, everyKm: everyKm, everyMonths: everyMonths)
    }

    func testDistanceStages() {
        let reminder = item(dueKm: 20_000, everyKm: 10_000)
        XCTAssertEqual(reminder.kmStage(odometerKm: 18_999), .ok)
        XCTAssertEqual(reminder.kmStage(odometerKm: 19_000), .soon)
        XCTAssertEqual(reminder.kmStage(odometerKm: 20_000), .overdue)
        XCTAssertEqual(reminder.kmStage(odometerKm: nil), .ok)
        XCTAssertEqual(item(dueKm: 5_000, everyKm: 2_000).kmStage(odometerKm: 4_700), .ok, "Short intervals warn later")
    }

    func testDateStagesCountWholeDays() {
        let reminder = item(dueDate: date(2027, 3, 31, 8))
        XCTAssertEqual(reminder.dateStage(now: date(2027, 2, 28), calendar: calendar), .ok)
        XCTAssertEqual(reminder.dateStage(now: date(2027, 3, 1, 23), calendar: calendar), .soon)
        XCTAssertEqual(reminder.dateStage(now: date(2027, 3, 31, 23), calendar: calendar), .soon, "Not overdue on the day")
        XCTAssertEqual(reminder.dateStage(now: date(2027, 4, 1, 0), calendar: calendar), .overdue)
    }

    func testWhicheverComesFirstWins() {
        let reminder = item(dueKm: 20_000, dueDate: date(2028, 1, 1))
        XCTAssertEqual(reminder.stage(odometerKm: 20_500, now: date(2027, 1, 1), calendar: calendar), .overdue)
    }

    func testMarkDoneMovesBothDuePointsFromTheActualService() {
        var reminder = item(dueKm: 20_000, dueDate: date(2027, 1, 1), everyKm: 10_000, everyMonths: 12)
        reminder.announcedKmStage = .overdue
        reminder.markDone(on: date(2027, 1, 20), odometerKm: 20_400, calendar: calendar)
        XCTAssertEqual(reminder.dueKm, 30_400)
        XCTAssertEqual(reminder.dueDate, date(2028, 1, 20))
        XCTAssertEqual(reminder.announcedKmStage, .ok)
        XCTAssertEqual(reminder.history.count, 1)
    }

    func testOneOffFinishes() {
        var reminder = item(dueKm: 80_000, dueDate: date(2027, 1, 1))
        reminder.markDone(on: date(2027, 1, 1), odometerKm: nil, calendar: calendar)
        XCTAssertTrue(reminder.isFinished)
        XCTAssertEqual(reminder.stage(odometerKm: 90_000), .ok)
    }

    func testReminderPlanSkipsThePastAndUsesTheMorning() {
        let now = date(2027, 1, 1)
        let far = item(dueDate: date(2027, 6, 15, 20)), near = item(dueDate: date(2027, 1, 10)), past = item(dueDate: date(2026, 12, 1))
        let plan = MaintenanceReminder.plan(for: [far, near, past, item(dueKm: 10)], now: now, calendar: calendar)
        XCTAssertEqual(plan.map(\.date), [date(2027, 1, 10, 10), date(2027, 5, 16, 10), date(2027, 6, 15, 10)])
        let many = (0..<60).map { _ in far }
        XCTAssertEqual(MaintenanceReminder.plan(for: many, now: now, calendar: calendar).count, MaintenanceReminder.limit)
    }
}

@MainActor
final class MaintenanceStoreTests: XCTestCase {
    private let car = MaintenanceCar(source: "home", carID: 1, vin: nil)
    private func makeStore() -> (MaintenanceStore, UserDefaults) {
        let defaults = UserDefaults(suiteName: "Maintenance-\(UUID().uuidString)")!
        return (MaintenanceStore(defaults: defaults, key: "m"), defaults)
    }
    private func item(dueKm: Double, carID: Int = 1) -> MaintenanceItem {
        MaintenanceItem(source: "home", carID: carID, kind: .tireRotation, dueKm: dueKm, everyKm: 10_000)
    }

    func testEachStageIsAnnouncedOnceAndSurvivesRelaunch() {
        let (store, defaults) = makeStore()
        store.save(item(dueKm: 20_000), odometerKm: 15_000)
        XCTAssertTrue(store.crossings(car: car, odometerKm: 18_000).isEmpty)
        XCTAssertEqual(store.crossings(car: car, odometerKm: 19_100).count, 1)
        let reloaded = MaintenanceStore(defaults: defaults, key: "m")
        XCTAssertTrue(reloaded.crossings(car: car, odometerKm: 19_200).isEmpty)
        XCTAssertEqual(reloaded.crossings(car: car, odometerKm: 20_001).count, 1)
        XCTAssertTrue(reloaded.crossings(car: car, odometerKm: 20_002).isEmpty)
        XCTAssertTrue(reloaded.crossings(car: car, odometerKm: .nan).isEmpty)
    }

    func testAlreadyCloseWhenCreatedIsNotAnnounced() {
        let (store, _) = makeStore()
        store.save(item(dueKm: 20_000), odometerKm: 19_500)
        XCTAssertTrue(store.crossings(car: car, odometerKm: 19_501).isEmpty)
        XCTAssertEqual(store.crossings(car: car, odometerKm: 20_000).count, 1)
    }

    func testCarsStaySeparateAndVINSurvivesNewServerAddress() {
        let (store, _) = makeStore()
        store.save(item(dueKm: 20_000), odometerKm: nil)
        store.save(item(dueKm: 20_000, carID: 2), odometerKm: nil)
        XCTAssertEqual(store.crossings(car: car, odometerKm: 21_000).map(\.carID), [1])

        store.attachVIN(for: MaintenanceCar(source: "home", carID: 1, vin: "VIN1"))
        XCTAssertEqual(store.items(for: MaintenanceCar(source: "domain", carID: 7, vin: "VIN1"), odometerKm: nil).count, 1)
        XCTAssertTrue(store.items(for: MaintenanceCar(source: "home", carID: 1, vin: "VIN2"), odometerKm: nil).isEmpty)
        XCTAssertEqual(store.items(for: car, odometerKm: nil).count, 1, "Before the VIN loads, the server and ID still match")
    }

    func testMostUrgentFirstAndClear() {
        let (store, defaults) = makeStore()
        store.save(item(dueKm: 40_000), odometerKm: 20_000)
        store.save(item(dueKm: 19_000), odometerKm: 20_000)
        store.save(item(dueKm: 20_500), odometerKm: 20_000)
        XCTAssertEqual(store.items(for: car, odometerKm: 20_000).map(\.dueKm), [19_000, 20_500, 40_000])
        var notified = -1
        store.onChange = { notified = $0.count }
        store.clear()
        XCTAssertEqual(notified, 0, "Clearing must also cancel scheduled notices")
        XCTAssertTrue(MaintenanceStore(defaults: defaults, key: "m").items.isEmpty)
    }

    func testDemoSamplesAreAddedOnce() {
        let (store, _) = makeStore()
        store.seedDemoIfNeeded()
        let count = store.items.count
        store.seedDemoIfNeeded()
        XCTAssertGreaterThan(count, 0)
        XCTAssertEqual(store.items.count, count)
    }

    func testNotificationPreferenceDefaultsOnForExistingUsers() throws {
        let old = try JSONDecoder().decode(NotificationPreferences.self, from: Data(#"{"enabled":true}"#.utf8))
        XCTAssertTrue(old.maintenance)
    }
}
