import SwiftUI
import Charts

/// Today's or tomorrow's hourly price and the cheapest run of hours to plug in.
struct HourlyPriceCard: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.scenePhase) private var scenePhase
    let prices: HourlyPrices
    let units: Units

    @AppStorage("tesstats.pvpc.chargingHours") private var chargingHours = 4
    @State private var showsTomorrow = false
    @State private var selection: Date?

    private var tax: Double { 1 + env.settings.config.effectivePVPCTaxPercent / 100 }

    var body: some View {
        // The current hour and "today" move on while the card is on screen.
        TimelineView(.everyMinute) { context in
            card(now: context.date)
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await env.refreshPVPC() }
        }
    }

    private func card(now: Date) -> some View {
        let tomorrow = PVPC.calendar.date(byAdding: .day, value: 1, to: now) ?? now
        let slots = prices.slots(on: showsTomorrow ? tomorrow : now)
        // Hours already gone are no use for deciding when to charge.
        let usable = showsTomorrow ? slots : slots.filter { $0.end > now }
        let window = HourlyPrices.cheapestWindow(in: usable, hours: chargingHours)
        return VStack(alignment: .leading, spacing: 14) {
            SectionHeader(L("Electricity price"), systemImage: "bolt.badge.clock")
            Picker(L("Day"), selection: $showsTomorrow) {
                Text(L("Today")).tag(false)
                Text(L("Tomorrow")).tag(true)
            }
            .pickerStyle(.segmented)
            .onChange(of: showsTomorrow) { _, _ in selection = nil }

            if slots.isEmpty {
                emptyMessage(now: now)
            } else {
                summary(slots: slots, now: now)
                chart(slots: slots, window: window, now: now)
                Divider().overlay(Brand.hairline)
                recommendation(window)
            }
            Text(L("PVPC energy price with taxes, without the fixed power charge. Source: Red Eléctrica."))
                .font(.caption2).foregroundStyle(Brand.textTertiary)
        }
        .card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hourly-price-card")
    }

    private func price(_ value: Double) -> String {
        value.formatted(.currency(code: "EUR").locale(units.locale).precision(.fractionLength(3)))
    }

    private func range(_ interval: DateInterval) -> String {
        "\(units.time(interval.start)) – \(units.time(interval.end))"
    }

    @ViewBuilder
    private func summary(slots: [HourlyPrices.Slot], now: Date) -> some View {
        let picked = selection.flatMap { date in slots.first { $0.start <= date && date < $0.end } }
        let current = showsTomorrow ? nil : slots.first { $0.start <= now && now < $0.end }
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                if let slot = picked ?? current {
                    Text(picked == nil ? L("Now") : range(DateInterval(start: slot.start, end: slot.end)))
                        .font(.caption).foregroundStyle(Brand.textSecondary)
                    Text("\(price(slot.price * tax))/kWh")
                        .font(.system(.title, design: .rounded).weight(.bold)).foregroundStyle(Brand.textPrimary)
                } else {
                    Text(L("Average")).font(.caption).foregroundStyle(Brand.textSecondary)
                    Text("\(price(slots.reduce(0) { $0 + $1.price } / Double(slots.count) * tax))/kWh")
                        .font(.system(.title, design: .rounded).weight(.bold)).foregroundStyle(Brand.textPrimary)
                }
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Spacer()
            if let low = slots.map(\.price).min(), let high = slots.map(\.price).max() {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(L("Lowest \(price(low * tax))"))
                    Text(L("Highest \(price(high * tax))"))
                }
                .font(.caption).foregroundStyle(Brand.textSecondary).monospacedDigit()
            }
        }
    }

    private func chart(slots: [HourlyPrices.Slot], window: HourlyPrices.Window?, now: Date) -> some View {
        Chart(slots) { slot in
            let recommended = window.map { $0.interval.start <= slot.start && slot.end <= $0.interval.end } ?? false
            let past = !showsTomorrow && slot.end <= now
            BarMark(xStart: .value("Start", slot.start.addingTimeInterval(180)),
                    xEnd: .value("End", slot.end.addingTimeInterval(-180)),
                    y: .value("Price", slot.price * tax))
                .foregroundStyle(recommended ? Brand.online : Brand.action)
                .opacity(past ? 0.25 : recommended ? 1 : 0.55)
                .cornerRadius(2)
                .accessibilityLabel(units.time(slot.start))
                .accessibilityValue(price(slot.price * tax))
            if !showsTomorrow, slot.id == slots.first?.id {
                RuleMark(x: .value("Now", now))
                    .foregroundStyle(Brand.textSecondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .accessibilityHidden(true)
            }
        }
        .chartXSelection(value: $selection)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 6)) { value in
                AxisGridLine().foregroundStyle(Brand.hairline)
                AxisValueLabel { if let date = value.as(Date.self) { Text(units.time(date)) } }
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(Brand.hairline)
                AxisValueLabel { if let number = value.as(Double.self) { Text(units.number(number, digits: 2)) } }
            }
        }
        .frame(height: 170)
    }

    private func recommendation(_ window: HourlyPrices.Window?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "powerplug.fill")
                    .foregroundStyle(Brand.online).frame(width: 36, height: 36)
                    .background(Brand.online.opacity(0.14), in: Circle())
                if let window {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Cheapest \(chargingHours) h in a row")).font(.caption).foregroundStyle(Brand.textSecondary)
                        Text(range(window.interval)).font(.headline).foregroundStyle(Brand.textPrimary)
                            .accessibilityIdentifier("cheapest-window")
                    }
                    Spacer()
                    Text("\(price(window.averagePrice * tax))/kWh")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Brand.online).monospacedDigit()
                } else {
                    Text(L("Fewer than \(chargingHours) h left today.")).font(.subheadline).foregroundStyle(Brand.textSecondary)
                    Spacer()
                }
            }
            Stepper(L("Charge for \(chargingHours) h"), value: $chargingHours, in: 1...12)
                .font(.subheadline)
        }
    }

    @ViewBuilder
    private func emptyMessage(now: Date) -> some View {
        VStack(spacing: 10) {
            if env.pvpc.status == .loading {
                ProgressView()
            } else if showsTomorrow, PVPC.calendar.component(.hour, from: now) < PVPC.publicationHour + 1 {
                Text(L("Tomorrow's prices are published at about 20:15, mainland Spain time."))
            } else {
                Text(L("Prices could not be downloaded."))
                Button(L("Try again")) { Task { await env.refreshPVPC(force: true) } }.tint(Brand.action)
            }
        }
        .font(.subheadline).foregroundStyle(Brand.textSecondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: 110)
    }
}
