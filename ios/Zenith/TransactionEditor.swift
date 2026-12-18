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
    @FocusState private var focus: Field?
    @ScaledMetric(relativeTo: .largeTitle) private var amountSize = 45
    @State private var showCalendar = false
    @Namespace private var modeSpace
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum EntryStep: String {
        case quick, manual
    }

    private enum Field {
        case text, amount
    }

    private static let entryModeKey = "zenith-entry-mode"

    private let calendar: Calendar
    private let dateRange: ClosedRange<Date>

    init(
        mode: TransactionEditorMode, month: String, subcategories: Subcategories, initialDay: String?,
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
        let lastMode = UserDefaults.standard.string(forKey: Self.entryModeKey).flatMap(EntryStep.init) ?? .quick
        _step = State(initialValue: original == nil ? lastMode : .manual)
        let initialDate = (original?.date ?? initialDay).flatMap { Self.localDate($0, calendar: calendar) } ?? today
        _date = State(initialValue: dateRange.contains(initialDate) ? initialDate : first)
        // The category gives the direction, so new amounts are positive; a stored sign is kept as text.
        _amount = State(initialValue: original.map { Self.editableAmount($0.amount) } ?? "")
        _category = State(initialValue: original?.category ?? .expenses)
        _subcategory = State(initialValue: original.map { Data($0.subcategory.utf8) })
        _note = State(initialValue: original?.note ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let error = validation ?? message { errorNotice(error) }
                    if mode.original == nil { modeSelector }
                    if step == .quick { quickFields } else { manualFields }
                }
                .padding(.horizontal, ZenithStyle.pageInset)
                .padding(.bottom, ZenithStyle.inset)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        }
        .foregroundStyle(ZenithStyle.ink)
        .tint(ZenithStyle.accent)
        .environment(\.calendar, calendar)
        .presentationBackground(ZenithStyle.surface)
        .presentationDetents([.fraction(0.74), .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isBusy)
        .onAppear {
            guard mode.original == nil else { return }
            focus = step == .quick ? .text : .amount
        }
    }

    // MARK: Layout

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: ZenithStyle.gap) {
            Text(title)
                .font(ZenithStyle.sectionTitle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button(requiresReload ? "Close" : "Cancel") { dismiss() }
                .foregroundStyle(ZenithStyle.accent)
                .frame(minHeight: 44)
                .disabled(isBusy)
        }
        .padding(.horizontal, ZenithStyle.pageInset)
        .padding(.top, 22)
        .padding(.bottom, ZenithStyle.compact)
    }

    private func errorNotice(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: ZenithStyle.gap) {
            Label(error, systemImage: "exclamationmark.circle")
                .foregroundStyle(ZenithStyle.negativeBalance)
                .accessibilityAddTraits(.updatesFrequently)
            if requiresReload {
                Button("Reload activity") { Task { await reload() } }
                    .foregroundStyle(ZenithStyle.accent)
                    .disabled(isReloading)
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(ZenithStyle.canvas, in: RoundedRectangle(cornerRadius: 14))
    }

    private var modeSelector: some View {
        HStack(spacing: ZenithStyle.compact) {
            modeSegment(.quick, title: "Quick", symbol: "bolt")
            modeSegment(.manual, title: "Manual", symbol: "list.bullet")
        }
        .padding(ZenithStyle.compact)
        .background(ZenithStyle.canvas, in: RoundedRectangle(cornerRadius: 16))
        .disabled(isBusy || requiresReload)
    }

    private func modeSegment(_ value: EntryStep, title: String, symbol: String) -> some View {
        let selected = step == value
        return Button {
            withAnimation(.snappy(duration: 0.25)) { switchStep(value) }
        } label: {
            Group {
                if typeSize.isAccessibilitySize { Text(title) } else { Label(title, systemImage: symbol) }
            }
                .font(.body.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(selected ? ZenithStyle.ink : ZenithStyle.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.white.opacity(0.14))
                            .matchedGeometryEffect(id: "mode", in: modeSpace)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var quickFields: some View {
        VStack(alignment: .leading, spacing: ZenithStyle.gap) {
            Text("What did you spend or receive?")
                .font(ZenithStyle.sectionTitle)
                .accessibilityAddTraits(.isHeader)
            TextField("Amount and description", text: $text, axis: .vertical)
                .lineLimit(2...5)
                .focused($focus, equals: .text)
                .padding(14)
                .background(ZenithStyle.canvas.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.12)))
            Button {
                withAnimation(.snappy) { showCalendar.toggle() }
            } label: {
                Label(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()),
                      systemImage: "calendar")
                    .foregroundStyle(ZenithStyle.ink)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Date")
            .accessibilityValue(date.formatted(date: .complete, time: .omitted))
            .accessibilityHint(showCalendar ? "Hides the calendar" : "Shows the calendar")
            if showCalendar { calendarPicker }
            Text("You can change the details before saving.")
                .font(.subheadline)
                .foregroundStyle(ZenithStyle.secondary)
        }
        .disabled(isBusy || requiresReload)
    }

    private var manualFields: some View {
        VStack(alignment: .leading, spacing: 0) {
            amountField
                .padding(.bottom, ZenithStyle.gap)
            separator
            row("Date") {
                Button {
                    withAnimation(.snappy) { showCalendar.toggle() }
                } label: {
                    menuValue(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Date")
                .accessibilityValue(date.formatted(date: .complete, time: .omitted))
            }
            if showCalendar { calendarPicker }
            separator
            row("Category") {
                Menu {
                    Picker("Category", selection: Binding(get: { category }, set: changeCategory)) {
                        ForEach(BudgetCategory.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                } label: {
                    menuValue(category.rawValue)
                }
                .accessibilityLabel("Category, \(category.rawValue)")
            }
            separator
            if creatingSubcategory {
                row("New subcategory") {
                    TextField("Name", text: $newName)
                        .multilineTextAlignment(.trailing)
                        .accessibilityLabel("New subcategory name")
                }
                separator
                if parsedText != nil {
                    row("Planned amount") {
                        TextField("Optional", text: $plannedAmount)
                            .keyboardType(.numbersAndPunctuation)
                            .multilineTextAlignment(.trailing)
                            .accessibilityLabel("Planned amount (optional)")
                    }
                    separator
                }
            } else {
                row("Subcategory") {
                    Menu {
                        Picker("Subcategory", selection: $subcategory) {
                            ForEach(subcategories[category], id: \.id) { item in
                                Text(item.name).tag(Data(item.name.utf8) as Data?)
                            }
                            if let original = mode.original, original.category == category,
                               !subcategories[category].contains(where: { TransactionValidation.sameName($0.name, original.subcategory) }) {
                                Text("\(original.subcategory) (from history)").tag(Data(original.subcategory.utf8) as Data?)
                            }
                        }
                        if mode.original == nil {
                            Divider()
                            Button("New subcategory", systemImage: "plus") {
                                subcategory = nil
                                creatingSubcategory = true
                            }
                        }
                    } label: {
                        menuValue(subcategoryName ?? "Choose…")
                    }
                    .accessibilityLabel("Subcategory, \(subcategoryName ?? "none chosen")")
                }
                separator
            }
            row("Description") {
                TextField("Optional", text: $note, axis: .vertical)
                    .lineLimit(1...3)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("Description")
            }
            separator
            if creatingSubcategory {
                Button("Choose an existing subcategory") {
                    creatingSubcategory = false
                    newName = ""
                }
                .foregroundStyle(ZenithStyle.accent)
                .frame(minHeight: 44)
                .padding(.top, ZenithStyle.compact)
            }
        }
        .disabled(isWriting || isReloading || requiresReload)
    }

    private var amountField: some View {
        VStack(alignment: .leading, spacing: ZenithStyle.compact) {
            Text("Amount (USD)").font(ZenithStyle.caption).foregroundStyle(ZenithStyle.secondary)
                .accessibilityHidden(true)
            TextField("Amount (USD)", text: $amount, prompt: Text("0.00").foregroundStyle(ZenithStyle.secondary.opacity(0.6)))
                .keyboardType(.decimalPad)
                .focused($focus, equals: .amount)
                .font(.system(size: amountSize, weight: .medium))
                .monospacedDigit()
        }
    }

    private var calendarPicker: some View {
        DatePicker("Date", selection: $date, in: dateRange, displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
            .padding(.bottom, ZenithStyle.compact)
            .onChange(of: date) { withAnimation(.snappy) { showCalendar = false } }
    }

    private var separator: some View {
        Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
    }

    @ViewBuilder
    private func row<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: ZenithStyle.compact))
            : AnyLayout(HStackLayout(spacing: ZenithStyle.gap))
        layout {
            Text(label).foregroundStyle(ZenithStyle.secondary)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            value()
        }
        .frame(minHeight: 52)
        .padding(.vertical, ZenithStyle.compact)
    }

    private func menuValue(_ text: String) -> some View {
        HStack(spacing: 6) {
            Text(text).multilineTextAlignment(.trailing)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(ZenithStyle.secondary)
                .accessibilityHidden(true)
        }
        .foregroundStyle(ZenithStyle.ink)
        .contentShape(Rectangle())
    }

    private var actions: some View {
        VStack(spacing: ZenithStyle.compact) {
            if !requiresReload {
                Button(action: primaryAction) {
                    ZStack {
                        Text(primaryTitle).opacity(isBusy ? 0 : 1)
                        if isBusy { ProgressView().tint(ZenithStyle.canvas) }
                    }
                    .font(.headline)
                    .foregroundStyle(ZenithStyle.canvas)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(ZenithStyle.accent.opacity(primaryEnabled ? 1 : 0.45), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!primaryEnabled)
                .accessibilityLabel(isBusy ? progressLabel : primaryTitle)
            }
            if let original = mode.original {
                Button("Delete transaction") { confirmDeletion = true }
                    .foregroundStyle(ZenithStyle.negativeBalance)
                    .frame(maxWidth: .infinity, minHeight: 44)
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
        .padding(.horizontal, ZenithStyle.pageInset)
        .padding(.top, ZenithStyle.gap)
        .padding(.bottom, ZenithStyle.gap)
        .background(ZenithStyle.surface)
    }

    private var primaryTitle: String {
        if step == .quick { return "Review" }
        return mode.original == nil ? "Save transaction" : "Save changes"
    }

    private var primaryEnabled: Bool {
        guard !isBusy else { return false }
        return step == .manual || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func primaryAction() {
        if step == .quick { Task { await readProposal() } } else { submit() }
    }

    private var subcategoryName: String? {
        subcategory.map { String(decoding: $0, as: UTF8.self) }
    }

    private var title: String {
        mode.original == nil ? "Add transaction" : "Edit transaction"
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

    /// Quick and Manual share one form: Manual keeps any parsed fields, Quick keeps its text.
    private func switchStep(_ value: EntryStep) {
        guard value != step else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        step = value
        validation = nil
        UserDefaults.standard.set(value.rawValue, forKey: Self.entryModeKey)
        focus = value == .quick ? .text : (amount.isEmpty ? .amount : nil)
    }

    private func readProposal() async {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard step == .quick, !input.isEmpty, !isBusy, !requiresReload else { return }
        validation = nil
        if parsedText == input {
            step = .manual
            focus = nil
            return
        }
        isParsing = true
        defer { isParsing = false }
        do {
            let proposal = try await parse(input)
            try Task.checkCancellation()
            let existing = TransactionValidation.existingSubcategory(for: proposal, in: subcategories)
            amount = Self.editableAmount(proposal.amount)
            category = proposal.category
            subcategory = existing.map { Data($0.utf8) }
            creatingSubcategory = existing == nil
            newName = existing == nil ? proposal.subcategory : ""
            plannedAmount = ""
            note = proposal.note
            parsedText = input
            step = .manual
            focus = nil
        } catch is CancellationError {
            return
        } catch let failure as TransactionParser.Failure {
            validation = failure.localizedDescription
        } catch {
            validation = "Could not read this transaction. Check your connection or enter it manually."
        }
    }

    private func submit() {
        guard step == .manual, !isBusy, !requiresReload else { return }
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
            if parsedText != nil && !input.isEmpty {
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

    /// Shows at least two decimals without rounding: 6.4 becomes 6.40 and 6.125 stays 6.125.
    private static func editableAmount(_ value: Decimal) -> String {
        let text = NSDecimalNumber(decimal: value).stringValue
        guard let dot = text.firstIndex(of: ".") else { return text + ".00" }
        let decimals = text.distance(from: text.index(after: dot), to: text.endIndex)
        return decimals < 2 ? text + String(repeating: "0", count: 2 - decimals) : text
    }

    private static func localDate(_ key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
