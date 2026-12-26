import SwiftUI

/// Everything printed on the report besides the trips themselves.
struct MileageReportHeader: Equatable {
    var driver: String
    var vehicle: String
    var plate: String
    var vin: String
    var tag: String
    var currency: String
    var distanceUnit: String
    var locale: Locale
}

/// Pick a month, set the rate, share the PDF. Nothing leaves the device until Share is tapped.
struct MileageReportView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var month: Date?
    @State private var filter: TripTagFilter = .work
    @State private var fileURL: URL?

    private var units: Units { Units(config: env.settings.config) }
    private var imperial: Bool { env.settings.config.units == .imperial }

    private var months: [Date] { MileageReport.months(in: env.history.drives) }
    private var selectedMonth: Date { month ?? months.first ?? Date() }

    private var report: MileageReport {
        MileageReport.make(drives: env.history.drives, tags: env.tripTags.tags, month: selectedMonth,
                           filter: filter, ratePerKm: env.settings.config.effectiveMileageRatePerKm,
                           imperial: imperial)
    }

    private var header: MileageReportHeader {
        let config = env.settings.config
        let carID = env.live.resolvedCarID
        let info = env.history.carInfo
        let name = env.live.cars.first { $0.id == carID }?.title ?? info?.name ?? "Tesla"
        let model = (info?.model).map { "Model \($0)" }
        return MileageReportHeader(
            driver: config.mileageDriverName.trimmingCharacters(in: .whitespacesAndNewlines),
            vehicle: [name, model].compactMap { $0 }.joined(separator: " · "),
            plate: config.mileagePlate.trimmingCharacters(in: .whitespacesAndNewlines),
            vin: info?.vin ?? "",
            tag: filter.filterLabel,
            currency: config.currencyCode,
            distanceUnit: units.distanceUnit,
            locale: units.locale)
    }

    private struct FileKey: Equatable {
        var report: MileageReport
        var header: MileageReportHeader
    }

    /// The rate is stored per km and edited in the unit the user drives in.
    private var rateBinding: Binding<Double> {
        let factor = imperial ? MileageReport.kmPerMile : 1
        return Binding(
            get: { (env.settings.config.effectiveMileageRatePerKm * factor * 10_000).rounded() / 10_000 },
            set: { env.settings.config.mileageRatePerKm = max(0, $0) / factor })
    }

    var body: some View {
        @Bindable var settings = env.settings
        let report = report
        let header = header

        Form {
            Section {
                Picker(L("Month"), selection: Binding(get: { selectedMonth }, set: { month = $0 })) {
                    ForEach(months, id: \.self) { Text(MileageReportPDF.monthTitle($0, locale: units.locale)).tag($0) }
                }
                Picker(L("Trips"), selection: $filter) {
                    ForEach(TripTagFilter.allCases) { Text($0.filterLabel).tag($0) }
                }
                .accessibilityIdentifier("mileage-filter")
            } footer: {
                Text(L("Tag a frequent route once and its trips are tagged for you: Trips → Frequent routes."))
            }

            Section {
                HStack {
                    Text(L("Rate per \(units.distanceUnit)")).foregroundStyle(Brand.textSecondary)
                    Spacer()
                    TextField("0.26", value: rateBinding, format: .number.precision(.fractionLength(0...4)))
                        .multilineTextAlignment(.trailing).keyboardTypeDecimal().frame(width: 90)
                    Text(env.settings.config.currencyCode).foregroundStyle(Brand.textTertiary)
                }
                TextField(L("Driver name"), text: $settings.config.mileageDriverName)
                TextField(L("Number plate"), text: $settings.config.mileagePlate)
            } header: {
                Text(L("Report details"))
            } footer: {
                Text(L("Check the rate with whoever reimburses you."))
            }

            Section {
                KeyValueRow(label: L("Trips"), value: "\(report.rows.count)")
                KeyValueRow(label: L("Distance"),
                            value: "\(MileageReportPDF.distance(report.totalDistance, locale: units.locale)) \(units.distanceUnit)")
                KeyValueRow(label: L("Amount"),
                            value: MileageReportPDF.money(report.totalAmount, currency: header.currency, locale: units.locale))
                if report.rows.isEmpty {
                    Text(L("No trips with this tag in this month."))
                        .font(.subheadline).foregroundStyle(Brand.textSecondary)
                } else if let fileURL {
                    ShareLink(item: fileURL) { Label(L("Share PDF"), systemImage: "square.and.arrow.up") }
                        .accessibilityIdentifier("mileage-share")
                } else {
                    ProgressView()
                }
            } header: {
                Text(L("Total"))
            }

            if !report.rows.isEmpty {
                Section(L("Preview")) {
                    MileageReportPDF.preview(report: report, header: header)
                        .listRowInsets(EdgeInsets())
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(Brand.background.ignoresSafeArea())
        .navigationTitle(L("Mileage report"))
        .navigationBarTitleDisplayModeInlineIfAvailable()
        .task(id: FileKey(report: report, header: header)) {
            fileURL = nil
            guard !report.rows.isEmpty else { return }
            // Typing changes the key on every letter; wait for a pause before rendering.
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            fileURL = MileageReportPDF.write(report: report, header: header)
        }
        .onDisappear { env.settings.save() }
    }
}
