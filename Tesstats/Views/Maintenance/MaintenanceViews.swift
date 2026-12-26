import SwiftUI

extension MaintenanceStage {
    var color: Color {
        switch self {
        case .ok: Brand.online
        case .soon: Brand.warning
        case .overdue: Brand.danger
        }
    }
}

extension MaintenanceItem {
    /// "In 650 km · in 12 days", or how far past due it is.
    @MainActor
    func statusText(odometerKm: Double?, units: Units) -> String {
        if isFinished { return L("Done") }
        var parts: [String] = []
        if let left = remainingKm(odometerKm: odometerKm) {
            parts.append(left > 0 ? L("In \(units.distance(km: left, digits: 0))")
                                  : L("\(units.distance(km: -left, digits: 0)) overdue"))
        } else if let dueKm {
            parts.append(L("At \(units.distance(km: dueKm, digits: 0))"))
        }
        if let days = remainingDays() {
            switch days {
            case ..<0: parts.append(L("Overdue since \(units.shortDate(dueDate))"))
            case 0: parts.append(L("Today"))
            case 1: parts.append(L("Tomorrow"))
            case 2...60: parts.append(L("In \(days) days"))
            default: parts.append(units.shortDate(dueDate))
            }
        }
        return parts.joined(separator: " · ")
    }
}

struct MaintenanceRow: View {
    let item: MaintenanceItem
    let odometerKm: Double?
    let units: Units

    var body: some View {
        let stage = item.stage(odometerKm: odometerKm)
        HStack(spacing: 12) {
            Image(systemName: item.kind.icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(item.isFinished ? Brand.textTertiary : stage.color)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(Brand.textPrimary)
                Text(item.statusText(odometerKm: odometerKm, units: units))
                    .font(.caption)
                    .foregroundStyle(stage == .ok || item.isFinished ? Brand.textSecondary : stage.color)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// Dashboard card: the most urgent reminders, or an invitation to add the first one.
struct MaintenanceCard: View {
    @Environment(AppEnvironment.self) private var env
    let units: Units

    var body: some View {
        let odometer = env.live.currentState?.odometer
        let items = env.maintenance.items(for: env.maintenanceCar(), odometerKm: odometer).filter { !$0.isFinished }
        NavigationLink {
            MaintenanceView()
        } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    SectionHeader(L("Maintenance"), systemImage: "wrench.and.screwdriver")
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .foregroundStyle(Brand.textTertiary)
                }
                if items.isEmpty {
                    Text(L("Add reminders by distance or date: tyres, filters, inspections…"))
                        .font(.subheadline).foregroundStyle(Brand.textSecondary)
                        .multilineTextAlignment(.leading)
                } else {
                    ForEach(items.prefix(3)) { MaintenanceRow(item: $0, odometerKm: odometer, units: units) }
                }
            }
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("dashboard-maintenance")
    }
}

struct MaintenanceView: View {
    @Environment(AppEnvironment.self) private var env
    @State private var editing: MaintenanceItem?
    @State private var completing: MaintenanceItem?

    private var units: Units { Units(config: env.settings.config) }
    private var odometer: Double? { env.live.currentState?.odometer }

    var body: some View {
        let items = env.maintenance.items(for: env.maintenanceCar(), odometerKm: odometer)
        ZStack {
            Brand.background.ignoresSafeArea()
            if items.isEmpty {
                EmptyStateView(systemImage: "wrench.and.screwdriver", title: L("No reminders yet"),
                               message: L("Add reminders by distance or date: tyres, filters, inspections…"))
            } else {
                ScrollView {
                    VStack(spacing: Metrics.cardSpacing) {
                        StatTile(title: L("Odometer"), value: units.distance(km: odometer, digits: 0),
                                 systemImage: "gauge.with.dots.needle.50percent")
                            .card()
                        ForEach(items) { card($0) }
                        Text(L("Date reminders arrive even with the app closed. Distance reminders arrive the next time the app reads the odometer. Everything is stored only on this device."))
                            .font(.caption).foregroundStyle(Brand.textTertiary)
                    }
                    .padding(.horizontal, Metrics.screenPadding)
                    .padding(.top, 8)
                }
                .scrollContentBackground(.hidden)
                .bottomScrollClearance()
            }
        }
        .navigationTitle(L("Maintenance"))
        .navigationBarTitleDisplayModeInlineIfAvailable()
        .toolbar {
            ToolbarItem(placement: .trailingBar) {
                Menu {
                    ForEach(MaintenanceKind.allCases) { kind in
                        Button { editing = draft(kind) } label: { Label(kind.title, systemImage: kind.icon) }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .tint(Brand.action)
                .accessibilityLabel(L("Add reminder"))
                .accessibilityIdentifier("maintenance-add")
            }
        }
        .sheet(item: $editing) { MaintenanceEditor(item: $0, odometerKm: odometer, units: units) }
        .sheet(item: $completing) { MaintenanceDoneSheet(item: $0, odometerKm: odometer, units: units) }
    }

    private func draft(_ kind: MaintenanceKind) -> MaintenanceItem {
        let car = env.maintenanceCar()
        var item = MaintenanceItem(source: car.source, carID: car.carID, vin: car.vin, kind: kind,
                                   everyKm: kind.suggestedEveryKm, everyMonths: kind.suggestedEveryMonths)
        if let every = item.everyKm { item.dueKm = (odometer ?? 0) + every }
        if item.dueKm == nil {
            item.dueDate = Calendar.current.date(byAdding: .month, value: item.everyMonths ?? 12, to: Date())
        }
        return item
    }

    private func card(_ item: MaintenanceItem) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            MaintenanceRow(item: item, odometerKm: odometer, units: units)
            if let last = item.history.first {
                Text(L("Last done: \(completionText(last))"))
                    .font(.caption).foregroundStyle(Brand.textTertiary)
            }
            HStack {
                if !item.isFinished {
                    Button(L("Mark as done")) { completing = item }
                        .accessibilityIdentifier("maintenance-done")
                }
                Spacer()
                Button(L("Edit")) { editing = item }
                    .accessibilityIdentifier("maintenance-edit")
            }
            .font(.subheadline.weight(.medium))
            .buttonStyle(.borderless)
            .tint(Brand.action)
        }
        .card()
    }

    private func completionText(_ completion: MaintenanceItem.Completion) -> String {
        [units.shortDate(completion.date), completion.odometerKm.map { units.distance(km: $0, digits: 0) }]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// Whole-number distance field in the user's unit, bound to kilometres.
private struct DistanceField: View {
    let title: String
    @Binding var km: Double?
    let units: Units

    private var factor: Double { units.distance == .imperial ? MileageReport.kmPerMile : 1 }

    var body: some View {
        HStack {
            Text(title).foregroundStyle(Brand.textSecondary)
            Spacer()
            TextField("—", value: Binding(get: { km.map { ($0 / factor).rounded() } },
                                          set: { km = $0.map { max(0, $0) * factor } }),
                      format: .number.precision(.fractionLength(0)))
                .multilineTextAlignment(.trailing).keyboardTypeNumberPad().frame(width: 110)
            Text(units.distanceUnit).foregroundStyle(Brand.textTertiary)
        }
    }
}

private struct MaintenanceEditor: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    @State var item: MaintenanceItem
    let odometerKm: Double?
    let units: Units
    @State private var confirmDelete = false

    private var exists: Bool { env.maintenance.items.contains { $0.id == item.id } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(item.kind.title, text: $item.customTitle)
                        .accessibilityIdentifier("maintenance-title")
                } header: {
                    Text(L("Name"))
                }
                Section {
                    Toggle(L("By distance"), isOn: Binding(
                        get: { item.dueKm != nil },
                        set: { on in
                            item.dueKm = on ? (odometerKm ?? 0) + (item.everyKm ?? 10_000) : nil
                            if !on { item.everyKm = nil }
                        }))
                        .tint(Brand.action)
                    if item.dueKm != nil {
                        DistanceField(title: L("Due at"), km: $item.dueKm, units: units)
                        DistanceField(title: L("Repeat every"), km: $item.everyKm, units: units)
                    }
                } footer: {
                    if let odometerKm { Text(L("Current odometer: \(units.distance(km: odometerKm, digits: 0)).")) }
                }
                Section {
                    Toggle(L("By date"), isOn: Binding(
                        get: { item.dueDate != nil },
                        set: { on in
                            item.dueDate = on ? Calendar.current.date(byAdding: .month, value: item.everyMonths ?? 12, to: Date()) : nil
                            if !on { item.everyMonths = nil }
                        }))
                        .tint(Brand.action)
                    if let due = item.dueDate {
                        DatePicker(L("Due on"), selection: Binding(get: { due }, set: { item.dueDate = $0 }),
                                   displayedComponents: .date)
                        Picker(L("Repeat"), selection: $item.everyMonths) {
                            Text(L("Never")).tag(Int?.none)
                            ForEach(monthChoices, id: \.self) { Text(L("Every \($0) months")).tag(Int?.some($0)) }
                        }
                    }
                } footer: {
                    Text(L("If you set both, whichever comes first counts. Check the intervals in your car's manual."))
                }
                if exists {
                    Button(L("Delete reminder"), role: .destructive) { confirmDelete = true }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Brand.background.ignoresSafeArea())
            .navigationTitle(item.kind.title)
            .navigationBarTitleDisplayModeInlineIfAvailable()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Save")) { save() }
                        // A finished one-off can still be renamed; anything else needs a due point.
                        .disabled(item.isFinished && item.history.isEmpty)
                }
            }
            .confirmationDialog(L("Delete this reminder and its history?"), isPresented: $confirmDelete,
                                titleVisibility: .visible) {
                Button(L("Delete reminder"), role: .destructive) {
                    env.maintenance.delete(item.id)
                    dismiss()
                }
            }
        }
        .tint(Brand.action)
        #if os(macOS)
        .frame(width: 460, height: 520)
        #endif
    }

    private var monthChoices: [Int] {
        Set([3, 6, 12, 24, 36, 48] + [item.everyMonths].compactMap { $0 }).sorted()
    }

    private func save() {
        item.customTitle = item.customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if item.everyKm == 0 { item.everyKm = nil }
        env.maintenance.save(item, odometerKm: odometerKm)
        dismiss()
    }
}

private struct MaintenanceDoneSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.dismiss) private var dismiss
    let item: MaintenanceItem
    let units: Units
    @State private var date = Date()
    @State private var odometer: Double?

    init(item: MaintenanceItem, odometerKm: Double?, units: Units) {
        self.item = item
        self.units = units
        _odometer = State(initialValue: odometerKm)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker(L("Date"), selection: $date, in: ...Date(), displayedComponents: .date)
                    DistanceField(title: L("Odometer"), km: $odometer, units: units)
                } footer: {
                    Text(item.everyKm == nil && item.everyMonths == nil
                         ? L("This reminder does not repeat, so it will be marked as finished.")
                         : L("The next reminder is counted from here."))
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(Brand.background.ignoresSafeArea())
            .navigationTitle(item.title)
            .navigationBarTitleDisplayModeInlineIfAvailable()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) {
                        env.maintenance.markDone(item.id, on: date, odometerKm: odometer)
                        dismiss()
                    }
                    .accessibilityIdentifier("maintenance-confirm-done")
                }
            }
        }
        .tint(Brand.action)
        .presentationDetents([.medium])
        #if os(macOS)
        .frame(width: 420, height: 280)
        #endif
    }
}
