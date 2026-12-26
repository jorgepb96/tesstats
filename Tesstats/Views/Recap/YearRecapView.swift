import SwiftUI
import UniformTypeIdentifiers

/// How far the current slide has run. Kept out of the view's own state so that thirty updates a
/// second redraw the progress bars and nothing else.
@MainActor
@Observable
private final class StoryClock {
    var progress = 0.0
}

/// The year in review, told as a full-screen story: tap to go on, hold to pause.
struct YearRecapView: View {
    let recap: YearRecap
    let units: Units

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase
    @State private var index = 0
    @State private var holding = false
    @State private var sharing = false
    @State private var pressStart: Date?
    @State private var clock = StoryClock()

    private var slides: [RecapSlide] { RecapSlide.slides(for: recap) }
    private var slide: RecapSlide { slides[min(index, slides.count - 1)] }
    private var isLast: Bool { index >= slides.count - 1 }
    /// Nothing moves on by itself for people who asked for less motion or use a screen reader.
    private var advancesAlone: Bool { !reduceMotion && !voiceOver }

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / RecapCanvas.width, max(proxy.size.height, 1) / 640, 1.7)
            ZStack {
                RecapBackground(colors: slide.palette, animated: !reduceMotion)
                    .id(slide)
                    .transition(.opacity)
                    .ignoresSafeArea()
                VStack(spacing: 0) {
                    Color.clear.frame(height: 62)
                    RecapSlideContent(slide: slide, recap: recap, units: units, still: reduceMotion)
                        .id(slide)
                        .transition(.opacity)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("recap-slide-\(slide.rawValue)")
                        .accessibilityAction(named: L("Next")) { move(1) }
                        .accessibilityAction(named: L("Previous")) { move(-1) }
                    Color.clear.frame(height: 58)
                }
                .frame(width: RecapCanvas.width, height: proxy.size.height / scale)
                .scaleEffect(scale)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .contentShape(Rectangle())
                .gesture(press(width: proxy.size.width))
                controls.frame(maxWidth: RecapCanvas.width * scale)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .driverSystemChromeHidden()
        .sensoryFeedback(.impact(weight: .light), trigger: index)
        .task(id: index) { await run() }
        .background { keyboardShortcuts }
        #if os(macOS)
        .frame(width: 430, height: 780)
        #endif
    }

    // MARK: Playback

    private func run() async {
        clock.progress = 0
        guard advancesAlone else { clock.progress = 1; return }
        let duration = slide.duration
        var last = Date()
        while clock.progress < 1 {
            try? await Task.sleep(for: .milliseconds(33))
            guard !Task.isCancelled else { return }
            let now = Date()
            if !holding, !sharing, scenePhase == .active {
                clock.progress = min(1, clock.progress + now.timeIntervalSince(last) / duration)
            }
            last = now
        }
        if !isLast { move(1) }
    }

    private func move(_ step: Int) {
        sharing = false
        let next = index + step
        guard next >= 0 else { return clock.progress = 0 }
        guard next < slides.count else { return dismiss() }
        withAnimation(.easeInOut(duration: 0.35)) { index = next }
    }

    private func press(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in
                holding = true
                if pressStart == nil { pressStart = Date() }
            }
            .onEnded { value in
                let held = Date().timeIntervalSince(pressStart ?? Date())
                holding = false
                pressStart = nil
                let x = value.translation.width, y = value.translation.height
                if y > 110, y > abs(x) {
                    dismiss()
                } else if abs(x) > 50 {
                    move(x < 0 ? 1 : -1)
                } else if held < 0.35, abs(x) < 12, abs(y) < 12 {
                    // Tapping past the end would close the summary by accident.
                    if value.location.x < width * 0.3 { move(-1) } else if !isLast { move(1) }
                }
            }
    }

    // MARK: Controls

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(slides.indices, id: \.self) { position in
                    StoryBar(clock: clock, position: position, current: index)
                }
            }
            .frame(height: 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Screen \(index + 1) of \(slides.count)"))
            HStack {
                HStack(spacing: 8) {
                    Image("Logo").renderingMode(.template).resizable().scaledToFit().frame(height: 12)
                    Text(verbatim: "Tesstats")
                }
                .font(.subheadline.weight(.bold)).opacity(0.9)
                .accessibilityHidden(true)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.headline.weight(.bold))
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Close"))
                .accessibilityIdentifier("recap-close")
            }
            Spacer()
            let card = RecapShareCard(slide: slide, recap: recap, units: units)
            ShareLink(item: card, preview: SharePreview(L("My \(String(recap.year)) with Tesstats"),
                                                        image: Image("Logo"))) {
                Label(L("Share"), systemImage: "square.and.arrow.up")
                    .font(.headline)
                    .padding(.horizontal, 24).padding(.vertical, 13)
                    .foregroundStyle(isLast ? Color.black : Color.white)
                    .background(isLast ? Color.white : Color.white.opacity(0.18), in: Capsule())
            }
            .buttonStyle(.plain)
            // The share sheet covers the story, so hold it there until the next tap.
            .simultaneousGesture(TapGesture().onEnded { sharing = true })
            .accessibilityIdentifier("recap-share")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 10).padding(.bottom, 8)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var keyboardShortcuts: some View {
        Group {
            Button("") { move(1) }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { move(-1) }.keyboardShortcut(.leftArrow, modifiers: [])
        }
        .opacity(0).accessibilityHidden(true)
    }
}

private struct StoryBar: View {
    let clock: StoryClock
    let position: Int
    let current: Int

    var body: some View {
        GeometryReader { proxy in
            let filled = position < current ? 1 : position == current ? clock.progress : 0
            Capsule().fill(.white.opacity(0.3))
                .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: proxy.size.width * filled) }
                .clipShape(Capsule())
        }
    }
}

// MARK: - Sharing

/// The slide as a 1080 × 1920 picture, drawn only when someone actually shares it.
struct RecapShareCard: Transferable {
    let slide: RecapSlide
    let recap: YearRecap
    let units: Units

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { card in
            guard let data = await card.png() else { throw CocoaError(.fileWriteUnknown) }
            return data
        }
        .suggestedFileName { "tesstats-\($0.recap.year)-\($0.slide.rawValue).png" }
    }

    @MainActor
    func png() -> Data? {
        let renderer = ImageRenderer(content: picture)
        renderer.scale = 1080 / RecapCanvas.shareSize.width
        guard let image = renderer.cgImage else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    @MainActor
    var picture: some View {
        ZStack {
            RecapBackground(colors: slide.palette, animated: false)
            VStack(spacing: 0) {
                RecapSlideContent(slide: slide, recap: recap, units: units, hidesPlaces: true, still: true)
                HStack(spacing: 8) {
                    Image("Logo").renderingMode(.template).resizable().scaledToFit().frame(height: 13)
                    Text(verbatim: "Tesstats")
                    if slide != .intro, slide != .summary { Text(verbatim: "· \(recap.year)") }
                }
                .font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                .padding(.bottom, 24).padding(.top, 10)
            }
        }
        .frame(width: RecapCanvas.shareSize.width, height: RecapCanvas.shareSize.height)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Entry points

extension View {
    /// Computes the recap off the main thread and presents it.
    func yearRecapCover(year: Binding<Int?>) -> some View { modifier(YearRecapPresenter(year: year)) }
}

private struct YearRecapPresenter: ViewModifier {
    @Environment(AppEnvironment.self) private var env
    @Binding var year: Int?
    @State private var recap: YearRecap?

    func body(content: Content) -> some View {
        let presented = Binding(get: { recap != nil }, set: { if !$0 { recap = nil; year = nil } })
        content
            .task(id: year) {
                guard let year else { return }
                let drives = env.history.drives, charges = env.history.charges
                let pricing = env.chargePricing, config = env.settings.config
                let rated = env.history.carInfo?.efficiencyKwhPerKm.map { $0 * 1000 }
                let fresh = await Task.detached(priority: .userInitiated) {
                    YearRecapEngine.make(year: year, drives: drives, charges: charges, pricing: pricing,
                                         fuelPricePerLiter: config.fuelPricePerLiter,
                                         fuelLPer100km: config.fuelConsumptionLPer100km, ratedWhPerKm: rated)
                }.value
                guard !Task.isCancelled else { return }
                recap = fresh
                if fresh == nil { self.year = nil } else { env.recap.markSeen(year, car: env.recapCar) }
            }
            #if os(iOS)
            .fullScreenCover(isPresented: presented) { story }
            #else
            .sheet(isPresented: presented) { story }
            #endif
    }

    @ViewBuilder
    private var story: some View {
        if let recap { YearRecapView(recap: recap, units: Units(config: env.settings.config)) }
    }
}

/// The reminder on the dashboard, in December and January. Big until watched, then a slim row;
/// the cross removes it for good in both states.
struct YearRecapBanner: View {
    @Environment(AppEnvironment.self) private var env
    @State private var year: Int?
    @State private var playing: Int?

    var body: some View {
        // A stack, not a Group: a Group with nothing inside never runs its task.
        VStack(spacing: 0) {
            if let year, !env.recap.isDismissed(year, car: env.recapCar) {
                if env.recap.isSeen(year, car: env.recapCar) { slim(year) } else { full(year) }
            }
        }
        .padding(.bottom, isShown ? 0 : -Metrics.cardSpacing)
        .task(id: env.history.revision) {
            let drives = env.history.drives, now = Self.now
            let fresh = await Task.detached(priority: .utility) { () -> Int? in
                guard let season = YearRecapEngine.seasonYear(now: now) else { return nil }
                return YearRecapEngine.years(drives: drives, now: now).contains(season) ? season : nil
            }.value
            if !Task.isCancelled { year = fresh }
        }
        .yearRecapCover(year: $playing)
    }

    private var isShown: Bool { year.map { !env.recap.isDismissed($0, car: env.recapCar) } ?? false }

    /// Demo launches can pretend it is the season, so tests do not depend on the calendar.
    private static var now: Date {
        guard let raw = ProcessInfo.processInfo.environment["TESSTATS_RECAP_NOW"],
              let date = try? Date(raw, strategy: .iso8601) else { return Date() }
        return date
    }

    private func full(_ year: Int) -> some View {
        Button { playing = year } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: String(year))
                    .font(.system(size: 54, weight: .black)).fontWidth(.expanded)
                Text(L("Your year behind the wheel is ready"))
                    .font(.headline).multilineTextAlignment(.leading)
                Label(L("Watch it"), systemImage: "play.fill")
                    .font(.subheadline.weight(.bold)).foregroundStyle(.black)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(.white, in: Capsule())
                    .padding(.top, 8)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background { RecapBackground(colors: RecapSlide.intro.palette, animated: false) }
            .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("recap-banner")
        .overlay(alignment: .topTrailing) { close(year).foregroundStyle(.white) }
    }

    private func slim(_ year: Int) -> some View {
        HStack(spacing: 0) {
            Button { playing = year } label: {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles").foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background { RecapBackground(colors: RecapSlide.intro.palette, animated: false) }
                        .clipShape(Circle())
                    Text(L("Watch your \(String(year)) again"))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Brand.textPrimary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("recap-banner-again")
            close(year).foregroundStyle(Brand.textTertiary)
        }
        .padding(.leading, 14).padding(.vertical, 6).padding(.trailing, 4)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).strokeBorder(Brand.hairline))
    }

    private func close(_ year: Int) -> some View {
        Button {
            withAnimation(.snappy) { env.recap.dismiss(year, car: env.recapCar) }
        } label: {
            Image(systemName: "xmark").font(.subheadline.weight(.bold))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Dismiss"))
        .accessibilityHint(L("You can still watch it in Stats."))
        .accessibilityIdentifier("recap-dismiss")
    }
}

/// Every finished year, always available in Stats.
struct YearRecapLibraryCard: View {
    @Environment(AppEnvironment.self) private var env
    let units: Units
    @State private var years: [Int] = []
    @State private var playing: Int?

    var body: some View {
        VStack(spacing: 0) {
            if !years.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(L("Your year"), systemImage: "sparkles")
                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(years, id: \.self) { year in
                                Button { playing = year } label: {
                                    HStack(spacing: 10) {
                                        Text(verbatim: String(year)).font(.system(size: 26, weight: .black)).fontWidth(.expanded)
                                        Image(systemName: "play.fill").font(.subheadline)
                                    }
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 20).padding(.vertical, 18)
                                    .background { RecapBackground(colors: RecapSlide.intro.palette, animated: false) }
                                    .clipShape(RoundedRectangle(cornerRadius: Metrics.tightRadius, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L("Watch your \(String(year))"))
                                .accessibilityIdentifier("recap-library-\(year)")
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
                .card()
            }
        }
        .padding(.bottom, years.isEmpty ? -Metrics.cardSpacing : 0)
        .task(id: env.history.revision) {
            let drives = env.history.drives
            let fresh = await Task.detached(priority: .utility) { YearRecapEngine.years(drives: drives) }.value
            if !Task.isCancelled { years = fresh }
        }
        .yearRecapCover(year: $playing)
    }
}
