import SwiftUI
import ZenithDomain

struct NewMonthEditor: View {
    let months: [String]
    let rules: [RecurringEngine.Item]
    let today: String
    let isWriting: Bool
    let requiresReload: Bool
    let message: String?
    let create: (String, MonthPlan.Mode, String?, [RecurringEngine.Item]) async -> Void
    let reload: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var year: String
    @State private var number: Int
    @State private var mode: MonthPlan.Mode = .copy
    @State private var source: String?
    @State private var selection = RecurringSelection()

    init(initialMonth: String, months: [String], rules: [RecurringEngine.Item], today: String,
         isWriting: Bool, requiresReload: Bool, message: String?,
         create: @escaping (String, MonthPlan.Mode, String?, [RecurringEngine.Item]) async -> Void,
         reload: @escaping () async -> Void) {
        self.months = months
        self.rules = rules
        self.today = today
        self.isWriting = isWriting
        self.requiresReload = requiresReload
        self.message = message
        self.create = create
        self.reload = reload
        _year = State(initialValue: String(initialMonth.prefix(4)))
        _number = State(initialValue: Int(initialMonth.suffix(2)) ?? 1)
    }

    private var month: String { "\(year)-\(String(format: "%02d", number))" }
    private var validMonth: Bool { year != "0000" && MonthMath.contains(date: "\(month)-01", in: month) }
    private var defaultSource: String? {
        MonthMath.resolveSourceMonth(available: months, target: month, source: nil)
    }
    private var resolvedSource: String? {
        guard mode != .scratch else { return nil }
        return mode == .copy ? source ?? defaultSource : defaultSource
    }

    var body: some View {
        let due = validMonth ? rules.filter { $0.date(in: month) <= today } : []
        let items = selection.items(from: due, applied: [], locale: .current)
        let duplicate = months.contains(month)
        NavigationStack {
            Form {
                if let message { Section { Text(message).foregroundStyle(.secondary) } }
                Section("Budget month") {
                    Picker("Month", selection: $number) {
                        ForEach(Array((DateFormatter().standaloneMonthSymbols ?? []).enumerated()), id: \.offset) { index, name in
                            Text(name).tag(index + 1)
                        }
                    }
                    TextField("Year", text: $year)
                        .keyboardType(.numberPad)
                        .accessibilityLabel("Year")
                    if duplicate { Text("A budget already exists for this month.").foregroundStyle(.secondary) }
                }
                Section {
                    Picker("Start your plan", selection: $mode) {
                        Text("Copy a month").tag(MonthPlan.Mode.copy)
                        Text("Reset planned amounts").tag(MonthPlan.Mode.blank)
                        Text("Start from scratch").tag(MonthPlan.Mode.scratch)
                    }
                    if mode == .copy, !months.isEmpty {
                        Picker("Copy from", selection: $source) {
                            Text(defaultSource.map { "Default (\(budgetMonthLabel($0)))" } ?? "Default").tag(nil as String?)
                            ForEach(months, id: \.self) { key in Text(budgetMonthLabel(key)).tag(Optional(key)) }
                        }
                    }
                } footer: {
                    if mode == .blank, let resolvedSource {
                        Text("Uses subcategories from \(budgetMonthLabel(resolvedSource)) with planned amounts reset to zero.")
                    } else if mode != .scratch && months.isEmpty {
                        Text("There is no source budget yet. This month will start with no subcategories.")
                    }
                }
                if validMonth, !rules.isEmpty {
                    RecurringChecklist(month: month, due: due, upcoming: rules.filter { $0.date(in: month) > today },
                        applied: [], selection: $selection)
                }
            }
            .disabled(isWriting || requiresReload)
            .navigationTitle("New budget month")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(isWriting) }
                ToolbarItem(placement: .confirmationAction) {
                    if requiresReload {
                        Button("Reload") { Task { await reload() } }.disabled(isWriting)
                    } else {
                        Button("Create") {
                            if let items { Task { await create(month, mode, resolvedSource, items) } }
                        }
                        .disabled(isWriting || !validMonth || duplicate || items == nil)
                    }
                }
            }
        }
        .interactiveDismissDisabled(isWriting)
        .onChange(of: month) { _, _ in source = nil }
    }
}

struct RecurringEditor: View {
    let month: String
    let rules: [RecurringEngine.Item]
    let applied: Set<String>
    let today: String
    let isWriting: Bool
    let requiresReload: Bool
    let message: String?
    let apply: ([RecurringEngine.Item]) async -> Void
    let reload: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selection = RecurringSelection()

    var body: some View {
        let due = rules.filter { $0.date(in: month) <= today }
        let upcoming = rules.filter { $0.date(in: month) > today && !applied.contains($0.ruleID) }
        let items = selection.items(from: due, applied: applied, locale: .current)
        NavigationStack {
            Form {
                if let message { Section { Text(message).foregroundStyle(.secondary) } }
                RecurringChecklist(month: month, due: due, upcoming: upcoming, applied: applied, selection: $selection)
            }
            .disabled(isWriting || requiresReload)
            .navigationTitle("Recurring this month")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.disabled(isWriting) }
                ToolbarItem(placement: .confirmationAction) {
                    if requiresReload {
                        Button("Reload") { Task { await reload() } }.disabled(isWriting)
                    } else {
                        Button("Apply") {
                            if let items { Task { await apply(items) } }
                        }
                        .disabled(isWriting || items?.isEmpty != false)
                    }
                }
            }
        }
        .interactiveDismissDisabled(isWriting)
    }
}

private struct RecurringSelection {
    var omitted: Set<String> = []
    var overrides: [String: String] = [:]

    func items(from due: [RecurringEngine.Item], applied: Set<String>, locale: Locale) -> [RecurringEngine.Item]? {
        var items: [RecurringEngine.Item] = []
        for rule in due where !omitted.contains(rule.ruleID) && !applied.contains(rule.ruleID) {
            if let input = overrides[rule.ruleID] {
                guard let amount = TransactionValidation.parseAmount(input, locale: locale), amount >= 0 else { return nil }
                items.append(rule.withAmount(amount))
            } else {
                items.append(rule)
            }
        }
        return items
    }
}

private struct RecurringChecklist: View {
    let month: String
    let due: [RecurringEngine.Item]
    let upcoming: [RecurringEngine.Item]
    let applied: Set<String>
    @Binding var selection: RecurringSelection

    var body: some View {
        Section {
            if due.isEmpty { Text("No recurring transactions are due in this month yet.").foregroundStyle(.secondary) }
            ForEach(due) { rule in
                if applied.contains(rule.ruleID) {
                    VStack(alignment: .leading, spacing: 3) {
                        details(rule)
                        Text("Already added").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: included(rule)) { details(rule) }
                        if !selection.omitted.contains(rule.ruleID) {
                            TextField("Amount", text: amount(rule))
                                .keyboardType(.decimalPad)
                                .accessibilityLabel("Amount for \(rule.subcategory)")
                            if let input = selection.overrides[rule.ruleID],
                               TransactionValidation.parseAmount(input, locale: .current).map({ $0 >= 0 }) != true {
                                Text("Enter an amount of zero or more.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        } header: {
            Text("Due recurring transactions")
        } footer: {
            if due.contains(where: { !applied.contains($0.ruleID) }) { Text("Amount changes apply to this month only.") }
        }
        if !upcoming.isEmpty {
            Section("Upcoming") {
                ForEach(upcoming) { rule in
                    VStack(alignment: .leading, spacing: 4) {
                        details(rule)
                        AmountRow(label: "Amount", amount: rule.amount)
                    }
                }
            }
        }
    }

    private func details(_ rule: RecurringEngine.Item) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(rule.subcategory)
            Text("\(rule.category.rawValue) · \(rule.date(in: month))")
                .font(.caption).foregroundStyle(.secondary)
            if !rule.note.isEmpty { Text(rule.note).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func included(_ rule: RecurringEngine.Item) -> Binding<Bool> {
        Binding(get: { !selection.omitted.contains(rule.ruleID) }, set: { include in
            if include { selection.omitted.remove(rule.ruleID) } else { selection.omitted.insert(rule.ruleID) }
        })
    }

    private func amount(_ rule: RecurringEngine.Item) -> Binding<String> {
        Binding(get: {
            selection.overrides[rule.ruleID] ?? NSDecimalNumber(decimal: rule.amount).description(withLocale: Locale.current)
        }, set: { selection.overrides[rule.ruleID] = $0 })
    }
}

func budgetMonthLabel(_ key: String) -> String {
    let names = DateFormatter().standaloneMonthSymbols ?? []
    guard let number = Int(key.suffix(2)), names.indices.contains(number - 1) else { return key }
    return "\(names[number - 1]) \(key.prefix(4))"
}
