import Foundation

/// The downloaded prices, readable from any thread: charges are priced on background tasks and
/// inside Shortcuts, where there is no view model at hand.
final class PVPCPriceBook: @unchecked Sendable {
    static let shared = PVPCPriceBook(file: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("pvpc-prices.json"))
    static let demo = PVPC.demoPrices()

    private let file: URL?
    private let lock = NSLock()
    private var loaded: HourlyPrices?

    init(file: URL?) { self.file = file }

    var prices: HourlyPrices {
        lock.lock(); defer { lock.unlock() }
        return loadLocked()
    }

    private func loadLocked() -> HourlyPrices {
        if let loaded { return loaded }
        let stored = file.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([Int: Double].self, from: $0) }
        let prices = HourlyPrices(stored ?? [:])
        loaded = prices
        return prices
    }

    func merge(_ new: [Int: Double]) {
        guard !new.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        let merged = loadLocked().merging(new)
        loaded = merged
        if let file, let data = try? JSONEncoder().encode(merged.byHour) { try? data.write(to: file, options: .atomic) }
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        loaded = HourlyPrices()
        if let file { try? FileManager.default.removeItem(at: file) }
    }
}

/// Downloads Spain's hourly regulated prices from Red Eléctrica's public API. Only runs when the
/// user turned it on, and only ever sends the dates it is asking about.
@MainActor
@Observable
final class PVPCStore {
    enum Status: Equatable { case idle, loading, failed }

    /// Views read this so that new prices re-price what is on screen.
    private(set) var revision = 0
    private(set) var status: Status = .idle

    typealias Fetch = @Sendable (_ from: Date, _ through: Date) async throws -> [Int: Double]

    private let book: PVPCPriceBook
    private let fetch: Fetch
    private var upcomingTask: Task<Void, Never>?
    private var backfillTask: Task<Void, Never>?
    private var lastUpcomingAttempt: Date?
    /// Months the server had nothing for, so they are not asked for again until next launch.
    private var unavailable: Set<Date> = []

    init(book: PVPCPriceBook = .shared, fetch: @escaping Fetch = PVPCStore.download) {
        self.book = book
        self.fetch = fetch
    }

    /// Today, plus tomorrow once it is published.
    func refreshUpcoming(now: Date = Date(), force: Bool = false) async {
        if let upcomingTask { return await upcomingTask.value }
        let calendar = PVPC.calendar
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) else { return }
        let missingToday = book.prices.slots(on: now).isEmpty
        let missingTomorrow = calendar.component(.hour, from: now) >= PVPC.publicationHour
            && book.prices.slots(on: tomorrow).isEmpty
        guard force || missingToday || missingTomorrow else { return }
        if !force, let lastUpcomingAttempt, now.timeIntervalSince(lastUpcomingAttempt) < 600 { return }
        lastUpcomingAttempt = now
        let task = Task {
            status = .loading
            do {
                let prices = try await fetch(now, tomorrow)
                guard !Task.isCancelled else { return }
                store(prices)
                status = prices.isEmpty ? .failed : .idle
            } catch {
                if !Task.isCancelled { status = .failed }
            }
        }
        upcomingTask = task
        await task.value
        if upcomingTask == task { upcomingTask = nil }
    }

    /// Past prices for sessions that need them, one month per request, newest first.
    func backfill(charges: [ChargeRecord], pricing: ChargePricing, now: Date = Date()) {
        backfillTask?.cancel()
        let intervals = charges.filter { pricing.wantsHourlyPrice($0) }.map(\.pricingInterval)
        backfillTask = Task {
            let book = book
            let months = await Task.detached(priority: .utility) {
                PVPC.missingMonths(for: intervals, prices: book.prices, now: now)
            }.value
            for month in months where !unavailable.contains(month) {
                guard !Task.isCancelled,
                      let end = PVPC.calendar.dateInterval(of: .month, for: month)?.end.addingTimeInterval(-1) else { return }
                do {
                    let prices = try await fetch(month, min(end, now))
                    guard !Task.isCancelled else { return }
                    if prices.isEmpty { unavailable.insert(month) }
                    store(prices)
                    try await Task.sleep(for: .milliseconds(300))
                } catch {
                    return   // Offline or refused: the next load tries again.
                }
            }
        }
    }

    func waitForBackfill() async { await backfillTask?.value }

    func stop() {
        upcomingTask?.cancel()
        backfillTask?.cancel()
        upcomingTask = nil
        backfillTask = nil
        lastUpcomingAttempt = nil
        status = .idle
    }

    func clear() {
        stop()
        unavailable = []
        book.clear()
        revision += 1
    }

    private func store(_ prices: [Int: Double]) {
        guard !prices.isEmpty else { return }
        book.merge(prices)
        revision += 1
    }

    // MARK: Network

    nonisolated static func request(from: Date, through: Date) -> URLRequest? {
        let day = Date.ISO8601FormatStyle(timeZone: PVPC.calendar.timeZone).year().month().day()
        var components = URLComponents(string: "https://apidatos.ree.es/es/datos/mercados/precios-mercados-tiempo-real")
        components?.queryItems = [
            URLQueryItem(name: "start_date", value: from.formatted(day) + "T00:00"),
            URLQueryItem(name: "end_date", value: through.formatted(day) + "T23:59"),
            URLQueryItem(name: "time_trunc", value: "hour")
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    /// A throwaway session: no cookies, no cache, and none of the credentials used for TeslaMate.
    nonisolated static func download(from: Date, through: Date) async throws -> [Int: Double] {
        guard let request = request(from: from, through: through) else { throw URLError(.badURL) }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        // The API answers 502 with a JSON body when it has no data for those dates.
        if code == 502, String(decoding: data, as: UTF8.self).contains("No hay datos") { return [:] }
        guard code == 200 else { throw URLError(.badServerResponse) }
        return try PVPC.decode(data)
    }
}
