import SwiftUI
import ZenithDomain

enum TransactionEditorMode: Identifiable {
    case add, edit(TransactionRow)

    var id: UUID? { original?.id }

    var original: TransactionRow? {
        if case .edit(let row) = self { return row }
        return nil
    }
}

struct TransactionEditor: View {
    let mode: TransactionEditorMode
    let month: String
    let subcategories: Subcategories
    let isWriting: Bool
    let isReloading: Bool
    let requiresReload: Bool
    let message: String?
    let save: (TransactionDetails, Bool) async -> String?
    let delete: (TransactionRow) async -> Void
    let reload: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var date: Date
    @State private var amount: String
    @State private var category: BudgetCategory
    @State private var subcategory: Data?
    @State private var note: String
    @State private var creatingSubcategory = false
    @State private var newName = ""
    @State private var validation: String?
    @State private var confirmDeletion = false

    private let calendar: Calendar
    private let dateRange: ClosedRange<Date>

    init(
        mode: TransactionEditorMode, month: String, subcategories: Subcategories,
        isWriting: Bool, isReloading: Bool, requiresReload: Bool, message: String?,
        save: @escaping (TransactionDetails, Bool) async -> String?,
        delete: @escaping (TransactionRow) async -> Void, reload: @escaping () async -> Void
    ) {
        self.mode = mode
        self.month = month
        self.subcategories = subcategories
        self.isWriting = isWriting
        self.isReloading = isReloading
        self.requiresReload = requiresReload
        self.message = message
        self.save = save
        self.delete = delete
        self.reload = reload

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        self.calendar = calendar
        let today = calendar.startOfDay(for: .now)
        let first = Self.localDate(MonthMath.monthDayToDate(month, day: 1), calendar: calendar) ?? today
        let last = Self.localDate(MonthMath.monthDayToDate(month, day: 31), calendar: calendar) ?? first
        dateRange = first...last

        let original = mode.original
        let initialDate = original.flatMap { Self.localDate($0.date, calendar: calendar) } ?? today
        _date = State(initialValue: dateRange.contains(initialDate) ? initialDate : first)
        _amount = State(initialValue: original.map { NSDecimalNumber(decimal: $0.amount).stringValue } ?? "")
        _category = State(initialValue: original?.category ?? .expenses)
        _subcategory = State(initialValue: original.map { Data($0.subcategory.utf8) })
        _note = State(initialValue: original?.note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error = validation ?? message {
                    Section {
                        Label(error, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.secondary)
                            .accessibilityAddTraits(.updatesFrequently)
                        if requiresReload {
                            Button("Reload activity") { Task { await reload() } }
                                .disabled(isReloading)
                        }
                    }
                }
                Section {
                    LabeledContent("Amount (USD)") {
                        TextField("Amount (USD)", text: $amount, prompt: Text("0.00"))
                            .keyboardType(.numbersAndPunctuation)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                    }
                    DatePicker("Date", selection: $date, in: dateRange, displayedComponents: .date)
                    Picker("Category", selection: $category) {
                        ForEach(BudgetCategory.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    if creatingSubcategory {
                        TextField("New subcategory name", text: $newName)
                        Button("Choose an existing subcategory") {
                            creatingSubcategory = false
                            newName = ""
                        }
                    } else {
                        Picker("Subcategory", selection: $subcategory) {
                            Text("Choose a subcategory").tag(nil as Data?)
                            ForEach(subcategories[category], id: \.id) { item in
                                Text(item.name).tag(Data(item.name.utf8) as Data?)
                            }
                            if let original = mode.original, original.category == category,
                               !subcategories[category].contains(where: { TransactionValidation.sameName($0.name, original.subcategory) }) {
                                Text("\(original.subcategory) (from history)").tag(Data(original.subcategory.utf8) as Data?)
                            }
                        }
                        if mode.original == nil {
                            Button("Create a subcategory…") {
                                subcategory = nil
                                creatingSubcategory = true
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Description").accessibilityHidden(true)
                        TextField("Description", text: $note, prompt: Text("Optional"), axis: .vertical)
                            .accessibilityLabel("Description")
                    }
                }
                .disabled(isWriting || isReloading || requiresReload)

                if let original = mode.original {
                    Section {
                        Button("Delete transaction", role: .destructive) { confirmDeletion = true }
                            .disabled(isWriting || isReloading || requiresReload)
                            .confirmationDialog("Delete this transaction?", isPresented: $confirmDeletion, titleVisibility: .visible) {
                                Button("Delete", role: .destructive) {
                                    validation = nil
                                    Task { await delete(original) }
                                }
                            } message: {
                                Text("This will remove it from this month’s activity and totals.")
                            }
                    }
                }
            }
            .environment(\.calendar, calendar)
            .navigationTitle(mode.original == nil ? "Add transaction" : "Edit transaction")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: category) {
                subcategory = nil
                creatingSubcategory = false
                newName = ""
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(requiresReload ? "Close" : "Cancel") { dismiss() }
                        .disabled(isWriting || isReloading)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isWriting || isReloading {
                        ProgressView().accessibilityLabel(isWriting ? "Updating transaction" : "Reloading activity")
                    } else if !requiresReload {
                        Button("Save") { submit() }
                    }
                }
            }
        }
        .interactiveDismissDisabled(isWriting || isReloading)
    }

    private func submit() {
        let name = creatingSubcategory ? newName : subcategory.map { String(decoding: $0, as: UTF8.self) } ?? ""
        guard let value = TransactionValidation.parseAmount(amount, locale: locale) else {
            validation = amount.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Enter an amount." : "Enter a valid amount."
            return
        }
        let details = TransactionDetails(
            date: MonthMath.todayKey(at: date, timeZone: calendar.timeZone), category: category,
            subcategory: name, amount: value, note: note
        )
        if let error = TransactionValidation.inputError(details, month: month) {
            validation = error
            return
        }
        if let original = mode.original,
           !TransactionValidation.allowsEdit(details, original: original.details, in: subcategories) {
            validation = "Choose an existing subcategory for this category."
            return
        }
        validation = nil
        let createSubcategory = creatingSubcategory
        Task {
            if let name = await save(details, createSubcategory) {
                subcategory = Data(name.utf8)
                creatingSubcategory = false
                newName = ""
            }
        }
    }

    private static func localDate(_ key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
