import SwiftUI

/// Short verdict shown next to each version.
struct UpdateImpactBadge: View {
    let impact: UpdateImpact
    let units: Units

    var body: some View {
        switch impact.verdict {
        case .notEnoughTrips: Chip(text: L("Few trips"), color: Brand.textTertiary)
        case .noClearChange: Chip(text: L("No clear change"), color: Brand.textTertiary)
        case .lower: Chip(text: units.percent(impact.changePercent ?? 0, signed: true), color: Brand.online)
        case .higher: Chip(text: units.percent(impact.changePercent ?? 0, signed: true), color: Brand.warning)
        }
    }
}

struct UpdateImpactView: View {
    let impacts: [UpdateImpact]
    let units: Units

    var body: some View {
        ZStack {
            Brand.background.ignoresSafeArea()
            ScrollView {
                VStack(spacing: Metrics.cardSpacing) {
                    ForEach(impacts) { impact in card(impact) }
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(L("How to read this"), systemImage: "info.circle")
                        Text(L("Each version is compared with the one before it, matching trips of similar length and outside temperature. A change is only shown when it is larger than your trips vary by on their own."))
                        Text(L("It does not prove the update caused it: tyres, wheels, wind, load, speed and heating also change consumption."))
                    }
                    .font(.subheadline).foregroundStyle(Brand.textSecondary)
                    .card()
                }
                .padding(Metrics.screenPadding)
            }
            .bottomScrollClearance()
        }
        .navigationTitle(L("Impact of updates"))
        .navigationBarTitleDisplayModeInlineIfAvailable()
    }

    private func card(_ impact: UpdateImpact) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(impact.update.version).font(.headline).foregroundStyle(Brand.textPrimary)
                Spacer()
                Text(units.shortDate(impact.update.startDate)).font(.caption).foregroundStyle(Brand.textSecondary)
            }
            Text(explanation(impact))
                .font(.subheadline.weight(.medium)).foregroundStyle(color(impact.verdict))
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 12) {
                side(L("Before (\(impact.previousVersion))"), impact.before)
                side(L("After"), impact.after)
            }
        }
        .card()
    }

    private func color(_ verdict: UpdateImpact.Verdict) -> Color {
        switch verdict {
        case .lower: Brand.online
        case .higher: Brand.warning
        case .noClearChange: Brand.textPrimary
        case .notEnoughTrips: Brand.textSecondary
        }
    }

    private func explanation(_ impact: UpdateImpact) -> String {
        let change = units.percent(abs(impact.changePercent ?? 0), digits: 1)
        let margin = units.percent(impact.marginPercent ?? 0, digits: 1)
        return switch impact.verdict {
        case .notEnoughTrips: L("Not enough similar trips on both versions to compare.")
        case .noClearChange: L("No clear change in similar conditions (margin ±\(margin)).")
        case .lower: L("\(change) lower consumption in similar conditions (±\(margin)).")
        case .higher: L("\(change) higher consumption in similar conditions (±\(margin)).")
        }
    }

    private func side(_ title: String, _ side: UpdateImpact.Side) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Brand.textTertiary).lineLimit(1).minimumScaleFactor(0.7)
            Text(units.consumption(whPerKm: side.consumptionWhPerKm))
                .font(.title3.weight(.semibold)).foregroundStyle(Brand.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
            Text("\(L("\(side.trips) trips")) · \(units.distance(km: side.distanceKm, digits: 0))")
            if let temperature = side.temperatureC { Text(L("\(units.temperature(c: temperature)) on average")) }
        }
        .font(.caption).foregroundStyle(Brand.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
