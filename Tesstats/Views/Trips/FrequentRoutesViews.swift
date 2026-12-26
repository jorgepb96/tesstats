import SwiftUI
import Charts

/// "Home → Work" on one line, shared by every route surface.
struct RouteTitle: View {
    let origin: String
    let destination: String

    var body: some View {
        HStack(spacing: 6) {
            Text(origin).lineLimit(1)
            Image(systemName: "arrow.right").font(.caption).foregroundStyle(Brand.crimson)
            Text(destination).lineLimit(1)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Brand.textPrimary)
        .accessibilityElement(children: .combine)
    }
}

/// Signed difference against the route's average. Less is better for all three metrics; within
/// 2 % it stays neutral, because that is ordinary variation.
struct RouteDelta: View {
    let change: Double
    let units: Units

    var body: some View {
        Text(units.percent(change * 100, signed: true))
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(abs(change) < 0.02 ? Brand.textSecondary : change < 0 ? Brand.online : Brand.warning)
            .monospacedDigit()
    }
}

// MARK: - Trips block

struct FrequentRoutesCard: View {
    let routes: [FrequentRoute]
    let units: Units
    let rule: (RouteKey) -> TripTag?
    @State private var expanded = false

    private let collapsedCount = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(L("Frequent routes"), systemImage: TripsBlock.routes.icon)
            if routes.isEmpty {
                Text(L("Repeat a trip at least 3 times and it will appear here."))
                    .font(.subheadline).foregroundStyle(Brand.textSecondary)
            } else {
                ForEach(expanded ? routes : Array(routes.prefix(collapsedCount))) { route in
                    NavigationLink(value: route.key) { row(route) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("frequent-route")
                    Divider().overlay(Brand.hairline)
                }
                if routes.count > collapsedCount {
                    Button(expanded ? L("Show less") : L("Show all (\(routes.count))")) {
                        withAnimation(.snappy) { expanded.toggle() }
                    }
                    .font(.subheadline.weight(.medium)).tint(Brand.action)
                }
                Text(L("Uses your whole history, not the filters above."))
                    .font(.caption2).foregroundStyle(Brand.textTertiary)
            }
        }
        .card()
    }

    private func row(_ route: FrequentRoute) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                RouteTitle(origin: route.originName, destination: route.destinationName)
                HStack(spacing: 10) {
                    Text(L("\(route.drives.count) trips"))
                    Text(units.consumption(whPerKm: route.averageConsumptionWhPerKm))
                    if let cost = route.averageCost { Text(units.money(cost)) }
                }
                .font(.caption).foregroundStyle(Brand.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let tag = rule(route.key) {
                Image(systemName: tag.icon).font(.caption).foregroundStyle(Brand.driving)
                    .accessibilityLabel(tag.label)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Brand.textTertiary)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Card inside a trip

struct RouteComparisonCard: View {
    let route: FrequentRoute
    let comparison: RouteComparison
    let units: Units

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(L("Compared with this route"), systemImage: TripsBlock.routes.icon)
            if let change = comparison.consumption { row(L("Consumption"), "leaf.fill", change) }
            if let change = comparison.duration { row(L("Duration"), "clock", change) }
            if let change = comparison.cost { row(L("Cost"), "creditcard", change) }
            if let change = comparison.consumptionForTemperature {
                row(L("Consumption, allowing for temperature"), "thermometer.medium", change)
            }
            Text(L("Against the average of your other \(route.drives.count - 1) trips on this route."))
                .font(.caption2).foregroundStyle(Brand.textTertiary)
        }
        .card()
        .accessibilityIdentifier("route-comparison")
    }

    private func row(_ label: String, _ icon: String, _ change: Double) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.subheadline).foregroundStyle(Brand.textTertiary).frame(width: 22)
            Text(label).font(.subheadline).foregroundStyle(Brand.textSecondary)
            Spacer(minLength: 12)
            RouteDelta(change: change, units: units)
        }
    }
}

// MARK: - Route detail

struct FrequentRouteView: View {
    @Environment(AppEnvironment.self) private var env
    let route: FrequentRoute
    let units: Units
    @State private var visibleCount = 20

    private enum Metric { case consumption, cost }

    var body: some View {
        ZStack {
            Brand.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: Metrics.cardSpacing) {
                    averagesCard
                    tagCard
                    chartCard(L("Consumption"), icon: "leaf.fill", metric: .consumption)
                    if route.costs.count > 1 { chartCard(L("Cost"), icon: "creditcard", metric: .cost) }
                    temperatureCard
                    tripsCard
                }
                .padding(.horizontal, Metrics.screenPadding)
                .padding(.top, 4)
            }
            .scrollContentBackground(.hidden)
            .bottomScrollClearance()
        }
        .navigationTitle(L("Route"))
        .navigationBarTitleDisplayModeInlineIfAvailable()
    }

    private var averagesCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            RouteTitle(origin: route.originName, destination: route.destinationName)
            TileGrid(columns: 3) {
                StatTile(title: L("Trips"), value: "\(route.drives.count)")
                StatTile(title: L("Avg distance"), value: units.distance(km: route.averageDistanceKm))
                StatTile(title: L("Avg duration"),
                         value: units.duration(minutes: route.averageDurationMin.map { Int($0.rounded()) }))
                ConsumptionStat(title: L("Avg consumption"), whPerKm: route.averageConsumptionWhPerKm, units: units)
                StatTile(title: L("Avg cost"), value: units.money(route.averageCost))
            }
            if let best = route.bestDrive {
                Divider().overlay(Brand.hairline)
                NavigationLink(value: best) {
                    KeyValueRow(label: L("Most efficient trip"),
                                value: "\(units.shortDate(best.startDate)) · \(units.consumption(whPerKm: FrequentRouteEngine.consumption(of: best)))",
                                systemImage: "trophy")
                }
                .buttonStyle(.plain)
            }
        }
        .card()
    }

    private var tagCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(L("Tag automatically"), systemImage: "tag")
            Picker(L("Tag automatically"), selection: Binding(
                get: { env.tripTags.rule(for: route.key) },
                set: { env.tripTags.setRule($0, for: route, drives: env.history.drives) })) {
                Text(L("None")).tag(TripTag?.none)
                ForEach(TripTag.allCases) { Text($0.label).tag(TripTag?.some($0)) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("route-auto-tag")
            Text(L("Applies to past and future trips on this route. Tags you set by hand are kept."))
                .font(.caption2).foregroundStyle(Brand.textTertiary)
        }
        .card()
    }

    private func chartCard(_ title: String, icon: String, metric: Metric) -> some View {
        let points: [(id: Int, date: Date, value: Double)] = route.drives.compactMap { drive in
            let value = metric == .cost
                ? route.costs[drive.id]
                : FrequentRouteEngine.consumption(of: drive).map(units.consumptionValue)
            return value.map { (drive.id, drive.startDate, $0) }
        }
        let average = metric == .cost
            ? route.averageCost : route.averageConsumptionWhPerKm.map(units.consumptionValue)
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title, systemImage: icon)
            Chart {
                ForEach(points, id: \.id) { point in
                    LineMark(x: .value("Date", point.date), y: .value("Value", point.value))
                        .foregroundStyle(Brand.driving.opacity(0.45))
                    PointMark(x: .value("Date", point.date), y: .value("Value", point.value))
                        .foregroundStyle(Brand.driving).symbolSize(26)
                }
                if let average {
                    RuleMark(y: .value("Average", average))
                        .foregroundStyle(Brand.textTertiary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [5]))
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxis { AxisMarks { _ in AxisGridLine().foregroundStyle(Brand.hairline); AxisValueLabel() } }
            .frame(height: 170)
            Text(L("The dashed line is your average."))
                .font(.caption2).foregroundStyle(Brand.textTertiary)
        }
        .card()
    }

    private var temperatureCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(L("Temperature effect"), systemImage: "thermometer.medium")
            if let effect = route.temperatureEffect {
                let step = units.temp == .fahrenheit ? "18°F" : "10°C"
                Text(units.percent(effect.changePer10DegreesColder * 100, signed: true))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(effect.changePer10DegreesColder > 0 ? Brand.warning : Brand.online)
                Text(L("Change in consumption on this route for every \(step) colder."))
                    .font(.subheadline).foregroundStyle(Brand.textSecondary)
            } else {
                Text(L("No clear effect yet. It needs more trips at different temperatures."))
                    .font(.subheadline).foregroundStyle(Brand.textSecondary)
            }
        }
        .card()
    }

    private var tripsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(L("Trips"), systemImage: "list.bullet")
            LazyVStack(spacing: 12) {
                ForEach(route.drives.prefix(visibleCount)) { drive in
                    NavigationLink(value: drive) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(units.shortDateTime(drive.startDate))
                                    .font(.subheadline).foregroundStyle(Brand.textPrimary)
                                Text("\(units.consumption(whPerKm: FrequentRouteEngine.consumption(of: drive))) · \(units.duration(minutes: drive.durationMin))")
                                    .font(.caption).foregroundStyle(Brand.textSecondary)
                            }
                            Spacer()
                            if let change = route.comparison(for: drive)?.consumption {
                                RouteDelta(change: change, units: units)
                            }
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                .foregroundStyle(Brand.textTertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if route.drives.count > visibleCount {
                LoadMoreButton(remaining: route.drives.count - visibleCount) { visibleCount += 25 }
            }
        }
        .card()
    }
}
