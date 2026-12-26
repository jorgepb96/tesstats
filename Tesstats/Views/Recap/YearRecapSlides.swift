import SwiftUI

/// One screen of the year story.
enum RecapSlide: String, Identifiable, CaseIterable {
    case intro, distance, months, days, route, charging, savings, records, weather, personality, summary
    var id: String { rawValue }

    /// Slides without enough data behind them are skipped instead of shown half empty.
    static func slides(for recap: YearRecap) -> [RecapSlide] {
        allCases.filter { slide in
            switch slide {
            case .route: recap.topRoute != nil
            case .charging: recap.chargeSessions > 0 && recap.chargedKwh > 0
            case .savings: recap.savings != nil
            case .weather: (recap.hottestTrip?.value ?? 0) - (recap.coldestTrip?.value ?? 0) >= 5
            default: true
            }
        }
    }

    var duration: Double { self == .records || self == .days ? 9 : 7 }

    /// Dark enough for white text at every point of the gradient.
    var palette: [Color] {
        let hex: [UInt32] = switch self {
        case .intro: [0x0B1026, 0x2743C9, 0x7A1FA2, 0xC2185B]
        case .distance: [0x3A0A0A, 0xC62828, 0xD84315, 0x8E1A5B]
        case .months: [0x04222B, 0x00697A, 0x0B7A4B, 0x123A8C]
        case .days: [0x150A33, 0x4527A0, 0x0B63A5, 0x7B1FA2]
        case .route: [0x062B1D, 0x1B7A3D, 0x5E7A0B, 0x00606B]
        case .charging: [0x06131F, 0x0B7A5B, 0x0A5FB0, 0x1D3F9E]
        case .savings: [0x07261C, 0x0D7A55, 0x9A6A00, 0x146B2E]
        case .records: [0x2A0626, 0xAD1457, 0x6A1B9A, 0xBF360C]
        case .weather: [0x0A2A6B, 0x1565C0, 0xC2410C, 0x9F1D35]
        case .personality: [0x1B0B3B, 0x5E35B1, 0xB0257A, 0xC2410C]
        case .summary: [0x0B0D14, 0x1F3BB3, 0x5B1F9A, 0x0B1026]
        }
        return hex.map { Color(hex: $0) }
    }
}

/// Slides are laid out on a fixed-width canvas and scaled, so phone, tablet and the shared
/// picture all look the same.
enum RecapCanvas {
    static let width: CGFloat = 390
    static let shareSize = CGSize(width: 390, height: 693)
}

struct RecapBackground: View {
    let colors: [Color]
    var animated = true

    var body: some View {
        if animated {
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                mesh(context.date.timeIntervalSinceReferenceDate)
            }
        } else {
            mesh(2)
        }
    }

    private func mesh(_ time: Double) -> some View {
        func drift(_ base: Float, _ speed: Double, _ phase: Double) -> Float { base + Float(sin(time * speed + phase)) * 0.16 }
        let c = colors
        return MeshGradient(width: 3, height: 3, points: [
            [0, 0], [drift(0.5, 0.5, 0), 0], [1, 0],
            [0, drift(0.5, 0.4, 1)], [drift(0.5, 0.6, 2), drift(0.5, 0.5, 3)], [1, drift(0.5, 0.45, 4)],
            [0, 1], [drift(0.5, 0.55, 5), 1], [1, 1]
        ], colors: [c[0], c[1], c[0], c[2], c[0], c[1], c[3], c[2], c[0]])
    }
}

/// A number that counts up to its value.
private struct CountUp: View, @MainActor Animatable {
    var value: Double
    let format: (Double) -> String
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }
    var body: some View { Text(format(value)).monospacedDigit() }
}

/// The text and drawing of one slide. `still` draws the final frame, for the shared picture.
struct RecapSlideContent: View {
    let slide: RecapSlide
    let recap: YearRecap
    let units: Units
    /// Leaves out place names: the picture may end up anywhere.
    var hidesPlaces = false
    let still: Bool
    @State private var shown: Bool

    init(slide: RecapSlide, recap: YearRecap, units: Units, hidesPlaces: Bool = false, still: Bool = false) {
        self.slide = slide
        self.recap = recap
        self.units = units
        self.hidesPlaces = hidesPlaces
        self.still = still
        _shown = State(initialValue: still)
    }

    var body: some View {
        content
            .foregroundStyle(.white)
            .padding(.horizontal, 26)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.dynamicTypeSize, .large)
            .onAppear { shown = true }
    }

    @ViewBuilder
    private var content: some View {
        switch slide {
        case .intro: intro
        case .distance: distance
        case .months: months
        case .days: days
        case .route: route
        case .charging: charging
        case .savings: savings
        case .records: records
        case .weather: weather
        case .personality: personality
        case .summary: summary
        }
    }

    // MARK: Building blocks

    private func kicker(_ text: String) -> some View {
        Text(text).font(.system(size: 21, weight: .semibold)).opacity(0.9)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(Rise(shown: shown, delay: 0))
    }

    private func hero(_ text: some View, size: CGFloat = 76) -> some View {
        text.font(.system(size: size, weight: .black)).fontWidth(.expanded)
            .lineLimit(1).minimumScaleFactor(0.35)
    }

    private func counting(_ value: Double, size: CGFloat = 76, delay: Double = 0.2,
                          format: @escaping (Double) -> String) -> some View {
        hero(CountUp(value: shown ? value : 0, format: format)
            .animation(.easeOut(duration: 1.6).delay(delay), value: shown), size: size)
    }

    private func note(_ text: String, delay: Double = 1.2) -> some View {
        Text(text).font(.system(size: 20, weight: .medium))
            .fixedSize(horizontal: false, vertical: true)
            .modifier(Rise(shown: shown, delay: delay))
    }

    private func dayMonth(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(locale: units.locale).day().month(.wide))
    }

    // MARK: Slides

    private var intro: some View {
        VStack(spacing: 0) {
            Spacer()
            Text(L("Your year behind the wheel"))
                .font(.system(size: 26, weight: .bold)).multilineTextAlignment(.center)
                .modifier(Rise(shown: shown, delay: 0.2))
            hero(Text(verbatim: String(recap.year)), size: 118)
                .scaleEffect(shown ? 1 : 2.4).opacity(shown ? 1 : 0).blur(radius: shown ? 0 : 12)
                .animation(.spring(duration: 0.9, bounce: 0.25), value: shown)
            if !recap.isComplete {
                Text(L("So far")).font(.system(size: 18, weight: .semibold))
                    .padding(.horizontal, 16).padding(.vertical, 7)
                    .background(.white.opacity(0.18), in: Capsule())
                    .modifier(Rise(shown: shown, delay: 0.7))
            }
            RecapRoad(still: still).frame(height: 290)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .padding(.horizontal, -26)
                .opacity(shown ? 1 : 0).animation(.easeIn(duration: 0.8).delay(0.3), value: shown)
        }
    }

    private var distance: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            kicker(L("This year you drove"))
            counting(recap.distanceKm) { units.distance(km: $0, digits: 0) }
            note(yardstick, delay: 1.3)
            RecapWindingRoad(progress: shown ? 1 : 0)
                .frame(height: 210)
                .animation(.easeInOut(duration: 2.2).delay(0.3), value: shown)
                .padding(.vertical, 6)
            HStack(spacing: 12) {
                pill("\(units.number(Double(recap.trips)))", L("trips"))
                pill(units.number(Double(recap.drivingMinutes) / 60), L("hours at the wheel"))
            }
            .modifier(Rise(shown: shown, delay: 1.6))
            if let change = recap.distanceChangePercent, abs(change) >= 1 {
                note(change > 0
                     ? L("\(units.percent(change)) more than the year before.")
                     : L("\(units.percent(-change)) less than the year before."), delay: 1.9)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var yardstick: String {
        let mark = YearRecap.Yardstick.fitting(recap.distanceKm)
        let ratio = recap.distanceKm / mark.km
        guard ratio >= 1 else { return L("That is \(units.percent(ratio * 100)) of the Camino de Santiago.") }
        let times = units.number(ratio, digits: 1)
        return switch mark {
        case .camino: L("Like doing the Camino de Santiago \(times) times.")
        case .route66: L("Like driving Route 66 \(times) times.")
        case .transSiberian: L("Like crossing Siberia by train \(times) times.")
        case .equator: L("Like going around the Earth \(times) times.")
        case .moon: L("Like going to the Moon \(times) times.")
        }
    }

    private func pill(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 28, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.5)
            Text(label).font(.system(size: 14, weight: .medium)).opacity(0.85).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var months: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            kicker(L("Your biggest month"))
            if let top = recap.topMonth {
                hero(Text(monthName(top)), size: 62)
                    .modifier(Rise(shown: shown, delay: 0.9))
                note(L("\(units.distance(km: recap.monthlyKm[top], digits: 0)) in a single month."), delay: 1.2)
            }
            monthBars(height: 270, highlight: true).padding(.top, 24)
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func monthName(_ index: Int) -> String {
        let name = LanguageManager.calendar.standaloneMonthSymbols[index]
        return name.prefix(1).uppercased(with: units.locale) + name.dropFirst()
    }

    private func monthBars(height: CGFloat, highlight: Bool) -> some View {
        let most = max(recap.monthlyKm.max() ?? 1, 1)
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(0..<12, id: \.self) { index in
                let top = highlight && index == recap.topMonth
                VStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.white.opacity(top || !highlight ? 1 : 0.38))
                        .frame(height: shown ? max(4, height * recap.monthlyKm[index] / most) : 4)
                        .animation(.spring(duration: 0.8, bounce: 0.35).delay(0.15 + Double(index) * 0.05), value: shown)
                    Text(LanguageManager.calendar.veryShortStandaloneMonthSymbols[index])
                        .font(.system(size: 13, weight: top ? .black : .semibold)).opacity(top ? 1 : 0.75)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: height + 24, alignment: .bottom)
    }

    private var days: some View {
        VStack(alignment: .leading, spacing: 12) {
            Spacer()
            kicker(L("You drove on"))
            counting(Double(recap.activeDays.count), size: 92) { value in L("\(Int(value.rounded())) days") }
            RecapDayGrid(year: recap.year, activeDays: recap.activeDays, progress: shown ? 1 : 0)
                .frame(height: 300)
                .animation(.linear(duration: 2.4).delay(0.3), value: shown)
                .padding(.vertical, 8)
            if let weekday = recap.favoriteWeekday {
                note(L("Your favorite day to drive: \(LanguageManager.calendar.standaloneWeekdaySymbols[weekday - 1])."), delay: 2)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var route: some View {
        if let top = recap.topRoute {
            VStack(alignment: .leading, spacing: 14) {
                Spacer()
                kicker(L("The route you know by heart"))
                counting(Double(top.trips), size: 96) { L("\(Int($0.rounded())) times") }
                HStack(alignment: .top, spacing: 18) {
                    VStack(spacing: 0) {
                        Circle().strokeBorder(.white, lineWidth: 5).frame(width: 24, height: 24)
                        Rectangle().fill(.white).frame(width: 5)
                            .scaleEffect(y: shown ? 1 : 0, anchor: .top)
                            .animation(.easeInOut(duration: 1).delay(0.5), value: shown)
                        Image(systemName: "mappin.circle.fill").font(.system(size: 28))
                    }
                    VStack(alignment: .leading) {
                        Text(hidesPlaces ? L("Origin") : top.origin).modifier(Rise(shown: shown, delay: 0.4))
                        Spacer()
                        Text(hidesPlaces ? L("Destination") : top.destination).modifier(Rise(shown: shown, delay: 1.3))
                    }
                    .font(.system(size: 28, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
                }
                .frame(height: 210).padding(.vertical, 14)
                note(L("\(units.distance(km: top.distanceKm, digits: 0)) on this route alone."), delay: 1.6)
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var charging: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            kicker(L("You charged"))
            counting(recap.chargedKwh) { units.energy(kwh: $0, digits: 0) }
            RecapBattery(level: shown ? 1 : 0, still: still)
                .frame(width: 168, height: 250)
                .animation(.easeInOut(duration: 2).delay(0.3), value: shown)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            note(L("\(recap.chargeSessions) charging sessions."), delay: 1.3)
            note(recap.fastChargeShare >= 0.01
                 ? L("\(units.percent(recap.fastChargeShare * 100)) of the energy came from fast chargers.")
                 : L("Not a single fast charger all year."), delay: 1.6)
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var savings: some View {
        if let saved = recap.savings {
            VStack(alignment: .leading, spacing: 16) {
                Spacer()
                kicker(L("Compared with petrol, you saved about"))
                counting(saved.amount) { wholeMoney($0) }
                VStack(alignment: .leading, spacing: 18) {
                    costBar(L("Petrol"), icon: "fuelpump.fill", value: saved.fuelCost, of: saved.fuelCost, opacity: 0.4, delay: 0.5)
                    costBar(L("Electricity"), icon: "bolt.fill", value: saved.electricityCost, of: saved.fuelCost, opacity: 1, delay: 0.8)
                }
                .padding(.vertical, 22)
                note(L("And \(units.number(recap.co2AvoidedKg)) kg of CO₂ that never left an exhaust pipe."), delay: 1.6)
                Text(L("Estimate with the petrol price and consumption you set in Settings."))
                    .font(.system(size: 14)).opacity(0.8).modifier(Rise(shown: shown, delay: 1.9))
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func wholeMoney(_ value: Double) -> String {
        value.formatted(.currency(code: units.currency).locale(units.locale).precision(.fractionLength(0)))
    }

    private func costBar(_ title: String, icon: String, value: Double, of most: Double, opacity: Double, delay: Double) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                Text(wholeMoney(value)).monospacedDigit()
            }
            .font(.system(size: 19, weight: .bold))
            GeometryReader { proxy in
                Capsule().fill(.white.opacity(opacity))
                    .frame(width: shown ? max(26, proxy.size.width * value / max(most, 1)) : 26)
                    .animation(.spring(duration: 1.1, bounce: 0.2).delay(delay), value: shown)
            }
            .frame(height: 26)
        }
    }

    private struct RecordItem: Identifiable {
        let id: Int
        let icon: String, title: String, value: String, detail: String
    }

    private var recordItems: [RecordItem] {
        var items: [RecordItem] = []
        func add(_ icon: String, _ title: String, _ value: String, _ detail: String) {
            items.append(RecordItem(id: items.count, icon: icon, title: title, value: value, detail: detail))
        }
        if let trip = recap.longestTrip {
            add("road.lanes", L("Longest trip"), units.distance(km: trip.value, digits: 0), dayMonth(trip.date))
        }
        if let day = recap.busiestDay {
            add("calendar", L("Biggest day"), units.distance(km: day.distanceKm, digits: 0),
                day.trips > 1 ? "\(dayMonth(day.date)) · \(L("\(day.trips) trips"))" : dayMonth(day.date))
        }
        if let trip = recap.mostEfficientTrip {
            add("leaf.fill", L("Most efficient trip"), units.consumption(whPerKm: trip.value), dayMonth(trip.date))
        }
        if let charge = recap.biggestCharge {
            add("bolt.fill", L("Biggest charge"), units.energy(kwh: charge.value, digits: 0), dayMonth(charge.date))
        }
        return items
    }

    private var records: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            hero(Text(L("Your records")), size: 44).modifier(Rise(shown: shown, delay: 0)).padding(.bottom, 10)
            ForEach(recordItems) { item in
                let side: CGFloat = item.id.isMultiple(of: 2) ? -1 : 1
                HStack(spacing: 16) {
                    Image(systemName: item.icon).font(.system(size: 22, weight: .bold))
                        .frame(width: 52, height: 52).background(.white.opacity(0.2), in: Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.system(size: 15, weight: .semibold)).opacity(0.9)
                        Text(item.value).font(.system(size: 29, weight: .black)).lineLimit(1).minimumScaleFactor(0.6)
                        Text(item.detail).font(.system(size: 14, weight: .medium)).opacity(0.85).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .rotationEffect(.degrees(shown ? 0 : Double(side) * 12))
                .offset(x: shown ? 0 : side * 420)
                .animation(.spring(duration: 0.8, bounce: 0.3).delay(0.3 + Double(item.id) * 0.35), value: shown)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var weather: some View {
        if let cold = recap.coldestTrip, let hot = recap.hottestTrip {
            VStack(alignment: .leading, spacing: 20) {
                Spacer()
                kicker(L("You drove through everything"))
                extreme("snowflake", units.temperature(c: cold.value), L("Your coldest trip, on \(dayMonth(cold.date))."),
                        spin: -90, delay: 0.3)
                Rectangle().fill(.white.opacity(0.35)).frame(height: 1.5)
                    .scaleEffect(x: shown ? 1 : 0, anchor: .leading)
                    .animation(.easeInOut(duration: 0.8).delay(0.8), value: shown)
                extreme("sun.max.fill", units.temperature(c: hot.value), L("Your hottest trip, on \(dayMonth(hot.date))."),
                        spin: 90, delay: 1)
                Spacer()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func extreme(_ icon: String, _ value: String, _ text: String, spin: Double, delay: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 18) {
                Image(systemName: icon).font(.system(size: 58, weight: .bold)).frame(width: 74)
                    .rotationEffect(.degrees(shown ? 0 : spin))
                    .animation(.spring(duration: 1.2, bounce: 0.3).delay(delay), value: shown)
                hero(Text(value), size: 84)
            }
            Text(text).font(.system(size: 20, weight: .medium)).fixedSize(horizontal: false, vertical: true)
        }
        .modifier(Rise(shown: shown, delay: delay))
    }

    private var personality: some View {
        VStack(spacing: 16) {
            Spacer()
            kicker(L("At the wheel, you are"))
            ZStack {
                RecapRays(still: still).frame(width: 330, height: 330)
                Circle().fill(.white).frame(width: 164, height: 164)
                Image(systemName: recap.personality.icon)
                    .font(.system(size: 76, weight: .bold)).foregroundStyle(RecapSlide.personality.palette[1])
            }
            .scaleEffect(shown ? 1 : 0.2).opacity(shown ? 1 : 0)
            .animation(.spring(duration: 0.9, bounce: 0.45).delay(0.5), value: shown)
            hero(Text(recap.personality.title), size: 42).modifier(Rise(shown: shown, delay: 1))
            Text(recap.personality.reason).font(.system(size: 20, weight: .medium))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .modifier(Rise(shown: shown, delay: 1.3))
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer()
            HStack(alignment: .firstTextBaseline) {
                hero(Text(verbatim: String(recap.year)), size: 62)
                Spacer()
                if !recap.isComplete { Text(L("So far")).font(.system(size: 16, weight: .semibold)).opacity(0.85) }
            }
            HStack(spacing: 8) {
                Image(systemName: recap.personality.icon)
                Text(recap.personality.title)
            }
            .font(.system(size: 20, weight: .bold)).padding(.bottom, 20)
            monthBars(height: 90, highlight: false).padding(.bottom, 22)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                pill(units.distance(km: recap.distanceKm, digits: 0), L("driven"))
                pill(units.number(Double(recap.trips)), L("trips"))
                pill(units.number(Double(recap.drivingMinutes) / 60), L("hours at the wheel"))
                pill(units.number(Double(recap.activeDays.count)), L("days on the road"))
                if recap.chargedKwh > 0 { pill(units.energy(kwh: recap.chargedKwh, digits: 0), L("charged")) }
                if let consumption = recap.averageConsumptionWhPerKm {
                    pill(units.consumption(whPerKm: consumption), L("on average"))
                }
                if let trip = recap.longestTrip { pill(units.distance(km: trip.value, digits: 0), L("longest trip")) }
                if let saved = recap.savings { pill(wholeMoney(saved.amount), L("saved vs petrol (est.)")) }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Rise(shown: shown, delay: 0.1))
    }
}

private struct Rise: ViewModifier {
    let shown: Bool
    let delay: Double
    func body(content: Content) -> some View {
        content.opacity(shown ? 1 : 0).offset(y: shown ? 0 : 26)
            .animation(.spring(duration: 0.7, bounce: 0.2).delay(delay), value: shown)
    }
}

extension YearRecap.Personality {
    var title: String {
        switch self {
        case .nightOwl: L("Night owl")
        case .earlyBird: L("Early riser")
        case .longHauler: L("Mile eater")
        case .explorer: L("Explorer")
        case .clockwork: L("Clockwork")
        case .featherFoot: L("Feather foot")
        case .freeSpirit: L("Free spirit")
        }
    }
    var icon: String {
        switch self {
        case .nightOwl: "moon.stars.fill"
        case .earlyBird: "sunrise.fill"
        case .longHauler: "road.lanes"
        case .explorer: "safari.fill"
        case .clockwork: "clock.fill"
        case .featherFoot: "leaf.fill"
        case .freeSpirit: "wind"
        }
    }
    var reason: String {
        switch self {
        case .nightOwl: L("Many of your trips start after ten at night.")
        case .earlyBird: L("Many of your trips start before eight in the morning.")
        case .longHauler: L("When you set off, you go far: your trips are long.")
        case .explorer: L("You keep finding new places to go.")
        case .clockwork: L("Same route, trip after trip. The car almost knows the way.")
        case .featherFoot: L("You use less energy than your car's rated consumption.")
        case .freeSpirit: L("No habit defines you: a bit of everything, whenever it suits you.")
        }
    }
}

// MARK: - Drawings

/// A road running to the horizon, with moving lane marks.
private struct RecapRoad: View {
    let still: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { context in
            let time = still ? 0 : context.date.timeIntervalSinceReferenceDate
            Canvas { canvas, size in
                let middle = size.width / 2
                var road = Path()
                road.move(to: CGPoint(x: middle - 9, y: 0))
                road.addLine(to: CGPoint(x: middle + 9, y: 0))
                road.addLine(to: CGPoint(x: size.width * 1.08, y: size.height))
                road.addLine(to: CGPoint(x: -size.width * 0.08, y: size.height))
                road.closeSubpath()
                canvas.fill(road, with: .linearGradient(Gradient(colors: [.black.opacity(0.1), .black.opacity(0.55)]),
                                                        startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                let offset = (time * 0.55).truncatingRemainder(dividingBy: 1)
                for index in 0..<9 {
                    // Squaring the position is what makes near marks bigger and faster.
                    let near = pow((Double(index) + offset + 0.5) / 9, 2.4), far = pow((Double(index) + offset) / 9, 2.4)
                    guard near <= 1.1 else { continue }
                    let top = size.height * far, bottom = size.height * near
                    var mark = Path()
                    mark.move(to: CGPoint(x: middle - 1 - 9 * far, y: top))
                    mark.addLine(to: CGPoint(x: middle + 1 + 9 * far, y: top))
                    mark.addLine(to: CGPoint(x: middle + 1 + 9 * near, y: bottom))
                    mark.addLine(to: CGPoint(x: middle - 1 - 9 * near, y: bottom))
                    mark.closeSubpath()
                    canvas.fill(mark, with: .color(.white.opacity(0.35 + 0.65 * min(1, near))))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A winding route that draws itself, with a car at its tip.
private struct RecapWindingRoad: View, @MainActor Animatable {
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        GeometryReader { proxy in
            let path = Self.path(in: proxy.size)
            let reached = path.trimmedPath(from: 0, to: min(1, max(0.001, progress)))
            let tip = reached.currentPoint ?? .zero
            ZStack {
                path.stroke(.white.opacity(0.2), style: StrokeStyle(lineWidth: 16, lineCap: .round))
                reached.stroke(.white, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                Image(systemName: "car.fill").font(.system(size: 24, weight: .bold))
                    .foregroundStyle(RecapSlide.distance.palette[1])
                    .frame(width: 54, height: 54).background(.white, in: Circle())
                    .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
                    .position(tip)
            }
        }
        .accessibilityHidden(true)
    }

    private static func path(in size: CGSize) -> Path {
        var path = Path()
        let inset: CGFloat = 28, width = size.width, height = size.height
        path.move(to: CGPoint(x: 10, y: height - 14))
        path.addCurve(to: CGPoint(x: width * 0.5, y: height * 0.5),
                      control1: CGPoint(x: width * 0.55, y: height), control2: CGPoint(x: width * 0.05, y: height * 0.5))
        path.addCurve(to: CGPoint(x: width - inset, y: inset),
                      control1: CGPoint(x: width * 0.98, y: height * 0.5), control2: CGPoint(x: width * 0.5, y: 10))
        return path
    }
}

/// One dot per day, a row per month, lit in order.
private struct RecapDayGrid: View, @MainActor Animatable {
    let year: Int
    let activeDays: Set<Int>
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let calendar = Calendar.current
        let lengths = (1...12).map { month in
            calendar.date(from: DateComponents(year: year, month: month, day: 1))
                .flatMap { calendar.range(of: .day, in: .month, for: $0)?.count } ?? 30
        }
        let total = Double(lengths.reduce(0, +))
        Canvas { canvas, size in
            let label: CGFloat = 22
            let column = (size.width - label) / 31, row = size.height / 12
            let dot = min(column, row) * 0.74
            var ordinal = 0
            for month in 0..<12 {
                let y = row * (CGFloat(month) + 0.5)
                canvas.draw(Text(LanguageManager.calendar.veryShortStandaloneMonthSymbols[month])
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(0.8)),
                            at: CGPoint(x: 6, y: y))
                for day in 0..<lengths[month] {
                    ordinal += 1
                    let lit = activeDays.contains(ordinal) && Double(ordinal) <= progress * total
                    let rect = CGRect(x: label + column * CGFloat(day) + (column - dot) / 2, y: y - dot / 2, width: dot, height: dot)
                    canvas.fill(Path(ellipseIn: rect), with: .color(.white.opacity(lit ? 1 : 0.2)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A battery filling up, with a moving surface.
private struct RecapBattery: View, @MainActor Animatable {
    var level: Double
    let still: Bool
    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { context in
            let time = still ? 0 : context.date.timeIntervalSinceReferenceDate
            Canvas { canvas, size in
                let cap = CGRect(x: size.width * 0.33, y: 0, width: size.width * 0.34, height: 20)
                canvas.fill(Path(roundedRect: cap, cornerRadius: 7), with: .color(.white.opacity(0.9)))
                let body = CGRect(x: 4, y: 16, width: size.width - 8, height: size.height - 20)
                canvas.stroke(Path(roundedRect: body, cornerRadius: 34), with: .color(.white), lineWidth: 7)
                let inner = body.insetBy(dx: 11, dy: 11)
                canvas.clip(to: Path(roundedRect: inner, cornerRadius: 24))
                let surface = inner.maxY - inner.height * 0.86 * level
                var liquid = Path()
                liquid.move(to: CGPoint(x: inner.minX, y: inner.maxY))
                for step in 0...24 {
                    let x = inner.minX + inner.width * CGFloat(step) / 24
                    liquid.addLine(to: CGPoint(x: x, y: surface + sin(Double(step) / 3.6 + time * 3) * 5))
                }
                liquid.addLine(to: CGPoint(x: inner.maxX, y: inner.maxY))
                liquid.closeSubpath()
                canvas.fill(liquid, with: .linearGradient(Gradient(colors: [Color(hex: 0xB9F6CA), Color(hex: 0x1DE9B6)]),
                                                          startPoint: CGPoint(x: 0, y: inner.minY), endPoint: CGPoint(x: 0, y: inner.maxY)))
                var bolt = canvas.resolve(Image(systemName: "bolt.fill"))
                bolt.shading = .color(Color(hex: 0x06333A))
                canvas.draw(bolt, in: CGRect(x: size.width / 2 - 32, y: size.height / 2 - 36, width: 64, height: 88))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct RecapRays: View {
    let still: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { context in
            let turn = still ? 0 : context.date.timeIntervalSinceReferenceDate * 0.25
            Canvas { canvas, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = size.width / 2
                for index in 0..<14 {
                    let angle = Double(index) / 14 * 2 * .pi + turn
                    var ray = Path()
                    ray.move(to: center)
                    ray.addArc(center: center, radius: radius, startAngle: .radians(angle),
                               endAngle: .radians(angle + .pi / 14), clockwise: false)
                    ray.closeSubpath()
                    canvas.fill(ray, with: .radialGradient(Gradient(colors: [.white.opacity(0.5), .white.opacity(0)]),
                                                           center: center, startRadius: 70, endRadius: radius))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
