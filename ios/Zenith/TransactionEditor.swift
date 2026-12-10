import SwiftUI
import ZenithDomain

enum TransactionEditorMode {
    case add, edit(TransactionRow)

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
    let parse: (String) async throws -> TransactionDetails
    let save: (TransactionDetails, Decimal?) async -> String?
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
    @State private var step: EntryStep
    @State private var text = ""
    @State private var parsedText: String?
    @State private var isParsing = false
    @State private var plannedAmount = ""

    private enum EntryStep {
        case quick, manual, review
    }

    private let calendar: Calendar
    private let dateRange: ClosedRange<Date>

    init(
        mode: TransactionEditorMode, month: String, subcategories: Subcategories,
        isWriting: Bool, isReloading: Bool, requiresReload: Bool, message: String?,
        parse: @escaping (String) async throws -> TransactionDetails,
        save: @escaping (TransactionDetails, Decimal?) async -> String?,
        delete: @escaping (TransactionRow) async -> Void, reload: @escaping () async -> Void
    ) {
        self.mode = mode
        self.month = month
        self.subcategories = subcategories
        self.isWriting = isWriting
        self.isReloading = isReloading
        self.requiresReload = requiresReload
        self.message = message
        self.parse = parse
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
        _step = State(initialValue: original == nil ? .quick : .manual)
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
                if step == .quick {
                    Section {
                        TextField("What did you spend or receive?", text: $text, prompt: Text("10 Chipotle"), axis: .vertical)
                        Button("Enter manually") { showManualEntry() }
                    } footer: {
                        Text("Enter an amount and description. Review the suggestions before saving.")
                    }
                    .disabled(isBusy || requiresReload)
                } else {
                    transactionFields
                    if mode.original == nil {
                        Button(step == .review ? "Back to quick entry" : "Use quick entry") {
                            step = .quick
                            validation = nil
                        }
                        .disabled(isBusy || requiresReload)
                    }
                }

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
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(requiresReload ? "Close" : "Cancel") { dismiss() }
                        .disabled(isBusy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isBusy {
                        ProgressView().accessibilityLabel(progressLabel)
                    } else if !requiresReload {
                        if step == .quick {
                            Button("Review") { Task { await readProposal() } }
                                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        } else {
                            Button("Save") { submit() }
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled(isBusy)
    }

    private var transactionFields: some View {
        Section {
            LabeledContent("Amount (USD)") {
                TextField("Amount (USD)", text: $amount, prompt: Text("0.00"))
                    .keyboardType(.numbersAndPunctuation)
                    .autocorrectionDisabled()
                    .multilineTextAlignment(.trailing)
            }
            DatePicker("Date", selection: $date, in: dateRange, displayedComponents: .date)
            Picker("Category", selection: Binding(get: { category }, set: changeCategory)) {
                ForEach(BudgetCategory.allCases, id: \.self) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            if creatingSubcategory {
                TextField("New subcategory name", text: $newName)
                if step == .review {
                    TextField("Planned amount (optional)", text: $plannedAmount, prompt: Text("0.00"))
                        .keyboardType(.numbersAndPunctuation)
                }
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
    }

    private var title: String {
        if mode.original != nil { return "Edit transaction" }
        return step == .review ? "Review transaction" : "Add transaction"
    }

    private var isBusy: Bool { isParsing || isWriting || isReloading }

    private var progressLabel: String {
        if isParsing { return "Reading transaction" }
        return isWriting ? "Updating transaction" : "Reloading activity"
    }

    private func changeCategory(_ value: BudgetCategory) {
        guard value != category else { return }
        category = value
        resetSubcategory()
    }

    private func resetSubcategory() {
        subcategory = nil
        creatingSubcategory = false
        newName = ""
        plannedAmount = ""
    }

    private func showManualEntry() {
        if parsedText != nil {
            parsedText = nil
            category = .expenses
            resetSubcategory()
            amount = ""
            note = ""
        }
        step = .manual
        validation = nil
    }

    private func readProposal() async {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard step == .quick, !input.isEmpty, !isBusy, !requiresReload else { return }
        validation = nil
        if parsedText == input {
            step = .review
            return
        }
        isParsing = true
        defer { isParsing = false }
        do {
            let proposal = try await parse(input)
            try Task.checkCancellation()
            let existing = TransactionValidation.existingSubcategory(for: proposal, in: subcategories)
            amount = NSDecimalNumber(decimal: proposal.amount).stringValue
            category = proposal.category
            subcategory = existing.map { Data($0.utf8) }
            creatingSubcategory = existing == nil
            newName = existing == nil ? proposal.subcategory : ""
            plannedAmount = ""
            note = proposal.note
            parsedText = input
            step = .review
        } catch is CancellationError {
            return
        } catch let failure as TransactionParser.Failure {
            validation = failure.localizedDescription
        } catch {
            validation = "Could not read this transaction. Check your connection or enter it manually."
        }
    }

    private func submit() {
        guard step != .quick, !isBusy, !requiresReload else { return }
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
        var newAllocation: Decimal?
        if creatingSubcategory {
            let input = plannedAmount.trimmingCharacters(in: .whitespacesAndNewlines)
            if step == .review && !input.isEmpty {
                guard let planned = TransactionValidation.parseAmount(input, locale: locale) else {
                    validation = "Enter a valid planned amount."
                    return
                }
                newAllocation = planned
            } else {
                newAllocation = 0
            }
        }
        validation = nil
        Task {
            if let name = await save(details, newAllocation) {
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
