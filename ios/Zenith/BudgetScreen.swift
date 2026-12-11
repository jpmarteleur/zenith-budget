import SwiftUI
import ZenithDomain

struct BudgetScreen: View {
    let userID: UUID
    let repository: any BudgetRepository
    let session: SessionModel
    @State private var confirmSignOut = false

    var body: some View {
        NavigationStack {
            MonthContent(userID: userID, repository: repository, session: session)
                .id(userID)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right") {
                            confirmSignOut = true
                        }
                        .labelStyle(.iconOnly)
                        .disabled(session.signingOut)
                    }
                }
                .confirmationDialog("Sign out of Zenith on this iPhone?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                    Button("Sign out", role: .destructive) { Task { await session.signOut() } }
                }
        }
    }
}

private struct MonthContent: View {
    let userID: UUID
    let repository: any BudgetRepository
    let session: SessionModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var today = MonthMath.todayKey()
    @State private var month = MonthMath.currentMonthKey()
    @State private var months: [String]?
    @State private var rules: [RecurringEngine.Item]?
    @State private var recoveryMonth: String?
    @State private var autoAttempt: [String] = []
    @State private var blockedAutoDay: String?
    @State private var monthNotice: String?
    @State private var state = LoadState.loading
    @State private var isFetching = false
    @State private var gate = ActivityWriteGate()
    @State private var editor: MonthEditor?
    @State private var writeMessage: String?
    @State private var reloadFailed = false

    private enum LoadState {
        case loading, absent, failed, loaded(BudgetMonth)
    }

    private enum MonthEditor: Identifiable {
        case transaction(TransactionEditorMode)
        case allocation(BudgetCategory, Subcategory)
        case create
        case recurring

        var id: String {
            switch self {
            case .transaction(let mode): mode.original?.id.uuidString ?? "new-transaction"
            case .allocation(let category, let item): "\(category.rawValue):\(item.id)"
            case .create: "create-month"
            case .recurring: "apply-recurring"
            }
        }
    }

    var body: some View {
        Group {
            switch state {
            case .loading:
                ProgressView("Loading budget…")
            case .absent:
                status("No budget for this month", icon: "calendar", detail: activityMessage ?? "Create a budget to start planning this month.")
            case .failed:
                status("Couldn’t load your budget", icon: "exclamationmark.circle", detail: activityMessage ?? "Check your connection and try again.")
            case .loaded(let budget):
                monthList(budget).refreshable { if editor == nil { await load(allowAuto: true) } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(budgetMonthLabel(month))
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { monthMenu }
        }
        .task { await load(allowAuto: true) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, editor == nil { Task { await load(allowAuto: true) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            today = MonthMath.todayKey()
            if editor == nil { Task { await load(allowAuto: true) } }
        }
        .sheet(item: $editor, onDismiss: clearFormError) { editor in
            switch editor {
            case .create:
                NewMonthEditor(initialMonth: initialNewMonth, months: months ?? [], rules: rules ?? [], today: today,
                    isWriting: gate.isWriting || isFetching, requiresReload: gate.requiresReload, message: activityMessage,
                    create: createMonth, reload: { await load() })
            default:
                if case .loaded(let budget) = state { budgetEditor(editor, budget: budget) }
            }
        }
    }

    @ViewBuilder
    private func budgetEditor(_ editor: MonthEditor, budget: BudgetMonth) -> some View {
        switch editor {
        case .transaction(let mode):
            TransactionEditor(
                mode: mode, month: month, subcategories: budget.subcategories,
                isWriting: gate.isWriting, isReloading: isFetching, requiresReload: gate.requiresReload,
                message: activityMessage,
                parse: { text in
                    try await session.parseTransaction(text, subcategories: budget.subcategories, userID: userID)
                },
                save: { details, newAllocation in await save(details, newAllocation: newAllocation, mode: mode) },
                delete: { transaction in await delete(transaction) },
                reload: { await load() }
            )
        case .allocation(let category, let item):
            AllocationEditor(
                category: category, item: item, balance: budget.totals.remainingToBudget,
                isWriting: gate.isWriting, isReloading: isFetching, requiresReload: gate.requiresReload,
                message: activityMessage,
                save: { expected, excluded in
                    await saveAllocation(category: category, item: item, expected: expected, excluded: excluded)
                },
                reload: { await load() }
            )
        case .recurring:
            RecurringEditor(month: month, rules: rules ?? [], applied: budget.appliedRuleIDs, today: today,
                isWriting: gate.isWriting || isFetching, requiresReload: gate.requiresReload, message: activityMessage,
                apply: { await applyRecurring($0) }, reload: { await load() })
        case .create:
            EmptyView()
        }
    }

    private var initialNewMonth: String {
        if case .absent = state { return month }
        return months?.first.map { MonthMath.nextMonth(after: $0) } ?? month
    }

    private var monthMenu: some View {
        Menu {
            Button("Create month", systemImage: "plus") { editor = .create }
                .disabled(months == nil || rules == nil)
            if months == nil || rules == nil {
                Button("Reload months and rules", systemImage: "arrow.clockwise") { Task { await load() } }
            }
            let keys = Set((months ?? []) + [MonthMath.currentMonthKey()]).sorted(by: >)
            ForEach(keys, id: \.self) { key in
                Button {
                    guard key != month else { return }
                    month = key
                    monthNotice = nil
                    state = .loading
                    Task { await load(allowAuto: true) }
                } label: {
                    if key == month { Label(budgetMonthLabel(key), systemImage: "checkmark") }
                    else { Text(budgetMonthLabel(key)) }
                }
            }
        } label: {
            Label("Budget months", systemImage: "calendar").labelStyle(.iconOnly)
        }
        .disabled(!canWrite)
    }

    private func load(allowAuto: Bool = false) async {
        guard !isFetching, !gate.isWriting else { return }
        isFetching = true
        reloadFailed = false
        today = MonthMath.todayKey()
        let verifying = gate.requiresReload
        let target = recoveryMonth ?? month
        async let fetchedMonths = try? repository.months(userID: userID)
        async let fetchedRules = try? repository.recurringRules(userID: userID)
        do {
            let budget = try await repository.load(month: target, userID: userID)
            let catalog = await (fetchedMonths, fetchedRules)
            try Task.checkCancellation()
            months = catalog.0
            rules = catalog.1
            if target == month || budget != nil {
                month = target
                state = budget.map(LoadState.loaded) ?? .absent
            }
            if verifying, editor?.id != MonthEditor.create.id || budget != nil { editor = nil }
            recoveryMonth = nil
            gate.didReload()
            writeMessage = nil
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled {
                reloadFailed = true
                switch state {
                case .loaded: break
                default: if !verifying { state = .failed }
                }
            }
        }
        isFetching = false
        if allowAuto, !verifying, !reloadFailed, !Task.isCancelled, editor == nil { await applyDueAutomatically() }
    }

    private var activityMessage: String? {
        guard reloadFailed else { return writeMessage }
        let detail = "Could not reload activity. Check your connection and try again."
        return gate.requiresReload ? [writeMessage, detail].compactMap { $0 }.joined(separator: "\n\n") : detail
    }

    private var canWrite: Bool {
        !gate.isWriting && !gate.requiresReload && !isFetching
    }

    private func clearFormError() {
        if !gate.requiresReload { writeMessage = nil }
    }

    private func createMonth(_ target: String, mode: MonthPlan.Mode, source: String?, items: [RecurringEngine.Item]) async {
        guard canWrite, gate.begin() else { return }
        writeMessage = nil
        do {
            let budget = try await repository.createMonth(target, mode: mode, source: source, items: items, userID: userID)
            months = Set((months ?? []) + [target]).sorted(by: >)
            month = target
            state = .loaded(budget)
            if !items.isEmpty {
                do {
                    state = .loaded(try await repository.applyRecurring(items, month: target, userID: userID))
                } catch {
                    editor = nil
                    recoverRecurringWrite(month: target, message: "Your month was created. Reload to see which recurring transactions were added.")
                    return
                }
            }
            gate.finish()
            editor = nil
            await applyDueAutomatically(advanceOnly: true)
        } catch {
            if target == MonthMath.currentMonthKey() { blockedAutoDay = MonthMath.todayKey() }
            if (error as? TransactionWriteFailure)?.requiresReload != false { recoveryMonth = target }
            reportWriteFailure(error)
        }
    }

    private func applyRecurring(_ items: [RecurringEngine.Item]) async {
        guard canWrite, gate.begin() else { return }
        writeMessage = nil
        do {
            state = .loaded(try await repository.applyRecurring(items, month: month, userID: userID))
            gate.finish()
            editor = nil
            await applyDueAutomatically(advanceOnly: true)
        } catch {
            recoverRecurringWrite(month: month, message: "Reload to see which recurring transactions were added before trying again.")
        }
    }

    private func recoverRecurringWrite(month target: String, message: String) {
        if target == MonthMath.currentMonthKey() { blockedAutoDay = MonthMath.todayKey() }
        recoveryMonth = target
        reportWriteFailure(TransactionWriteFailure(message: message, requiresReload: true))
    }

    private func applyDueAutomatically(advanceOnly: Bool = false) async {
        let current = String(today.prefix(7))
        guard let rules, !rules.isEmpty, months?.contains(current) == true, blockedAutoDay != today,
              !advanceOnly || month == current,
              canWrite, gate.begin() else { return }
        let day = today
        monthNotice = nil
        defer { if gate.isWriting { gate.finish() } }
        do {
            let budget: BudgetMonth
            if current == month, case .loaded(let loaded) = state {
                budget = loaded
            } else {
                guard let loaded = try await repository.load(month: current, userID: userID) else { return }
                budget = loaded
            }
            guard MonthMath.todayKey() == day else { return }
            let key = "zenith-recurring-watermark:\(userID.uuidString):\(current)"
            let previous = UserDefaults.standard.integer(forKey: key)
            let due = RecurringEngine.dueItems(rules, month: current, today: day, watermark: previous, applied: budget.appliedRuleIDs)
            if !due.isEmpty {
                guard !advanceOnly else { return }
                let attempt = [day] + due.map(\.ruleID).sorted()
                guard autoAttempt != attempt else { return }
                autoAttempt = attempt
                do {
                    let saved = try await repository.applyRecurring(due, month: current, userID: userID)
                    if current == month { state = .loaded(saved) }
                } catch {
                    recoverRecurringWrite(month: current, message: "Reload this month to verify automatic recurring transactions.")
                    return
                }
            }
            UserDefaults.standard.set(RecurringEngine.watermarkAfterSuccess(month: current, today: day, previous: previous), forKey: key)
        } catch {
            monthNotice = "Could not check this month’s recurring transactions. Refresh to try again."
        }
    }

    private func save(_ details: TransactionDetails, newAllocation: Decimal?, mode: TransactionEditorMode) async -> String? {
        guard case .loaded(var budget) = state, canWrite, gate.begin() else { return nil }
        writeMessage = nil
        reloadFailed = false
        var prepared: PreparedAddition?
        do {
            let row: TransactionRow
            switch mode {
            case .add:
                let addition = try await repository.prepareAddition(details, newAllocation: newAllocation, month: month, userID: userID)
                prepared = addition
                budget.subcategories = addition.subcategories
                state = .loaded(budget)
                row = try await repository.insert(addition.details, month: month, userID: userID)
            case .edit(let original):
                row = try await repository.update(details, id: original.id, month: month, userID: userID)
            }
            budget.record(row)
            state = .loaded(budget)
            gate.finish()
            editor = nil
            return nil
        } catch {
            reportWriteFailure(error, subcategorySaved: prepared?.createdSubcategory == true)
            return prepared?.details.subcategory
        }
    }

    private func saveAllocation(category: BudgetCategory, item: Subcategory, expected: Decimal, excluded: Bool) async {
        guard case .loaded(var budget) = state, canWrite, gate.begin() else { return }
        writeMessage = nil
        reloadFailed = false
        do {
            budget.subcategories = try await repository.saveAllocation(
                category: category, original: item, expected: expected, excluded: excluded, month: month, userID: userID
            )
            state = .loaded(budget)
            gate.finish()
            editor = nil
        } catch {
            reportWriteFailure(error)
        }
    }

    private func delete(_ transaction: TransactionRow) async {
        guard case .loaded(var budget) = state, canWrite, gate.begin() else { return }
        writeMessage = nil
        reloadFailed = false
        do {
            try await repository.delete(id: transaction.id, month: month, userID: userID)
            budget.transactions.removeAll { $0.id == transaction.id }
            state = .loaded(budget)
            gate.finish()
            editor = nil
        } catch {
            reportWriteFailure(error)
        }
    }

    private func reportWriteFailure(_ error: any Error, subcategorySaved: Bool = false) {
        let failure = error as? TransactionWriteFailure
        let message = failure?.message ?? "Could not complete the request. Reload activity and check the result before trying again."
        writeMessage = subcategorySaved ? "The new subcategory was saved. \(message)" : message
        gate.finish(requiresReload: failure?.requiresReload ?? true)
    }

    private func status(_ title: String, icon: String, detail: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: {
            Text(detail)
        } actions: {
            if case .absent = state, canWrite, months != nil, rules != nil {
                Button("Create month") { editor = .create }
                    .buttonStyle(.borderedProminent)
            }
            Button("Refresh") {
                Task { await load(allowAuto: true) }
            }
            .buttonStyle(.bordered)
            .disabled(isFetching || gate.isWriting)
        }
    }

    private func monthList(_ budget: BudgetMonth) -> some View {
        let totals = budget.totals
        return List {
            if let monthNotice { Section { Text(monthNotice).foregroundStyle(.secondary) } }
            if let activityMessage, gate.requiresReload || reloadFailed {
                Section {
                    Label(activityMessage, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                    Button("Reload activity") { Task { await load() } }
                        .disabled(isFetching || gate.isWriting)
                }
            }
            Section("This month") {
                let remaining = totals.remainingToBudget
                let shownRemaining = BudgetCalculator.planStatus(remaining) == .allocated ? 0 : remaining
                AmountRow(label: "Remaining to allocate", amount: shownRemaining, highlightNegative: true)
                AmountRow(label: "Remaining to spend", amount: totals.remainingToSpend, highlightNegative: true)
            }
            Section("Categories") {
                ForEach(totals.categories, id: \.category) { category in
                    CategorySummary(category: category, canEdit: canWrite) { item in
                        editor = .allocation(category.category, item)
                    }
                }
            }
            Section("Transactions") {
                Button {
                    editor = .transaction(.add)
                } label: {
                    Label(budget.transactions.isEmpty ? "Add first transaction" : "Add transaction", systemImage: "plus.circle.fill")
                }
                .disabled(!canWrite)
                if let rules, !rules.isEmpty {
                    Button("Recurring", systemImage: "repeat") { editor = .recurring }
                        .disabled(!canWrite)
                } else if rules == nil {
                    Button("Reload recurring rules", systemImage: "arrow.clockwise") { Task { await load() } }
                        .disabled(!canWrite)
                }
                if budget.transactions.isEmpty {
                    Text("No transactions this month.").foregroundStyle(.secondary)
                } else {
                    ForEach(budget.transactions) { transaction in
                        Button {
                            editor = .transaction(.edit(transaction))
                        } label: {
                            HStack {
                                TransactionSummary(transaction: transaction)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Edit or delete transaction")
                        .disabled(!canWrite)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}

private struct CategorySummary: View {
    let category: CategoryTotals
    let canEdit: Bool
    let edit: (Subcategory) -> Void

    var body: some View {
        if category.subcategories.isEmpty {
            heading
        } else {
            DisclosureGroup { subcategories } label: { heading }
        }
    }

    private var heading: some View {
        let activity = BudgetCalculator.activity(category: category.category, expected: category.expected, actual: category.actual)
        return VStack(alignment: .leading, spacing: 5) {
            Text(category.category.rawValue).font(.headline)
            AmountRow(label: "Planned", amount: category.expected)
            AmountRow(label: category.category.goalVerb?.capitalized ?? "Recorded", amount: category.actual)
            if category.category.goalVerb == nil && (category.expected != 0 || category.actual != 0) {
                AmountRow(label: activity.label == "over" ? "Over plan" : "Left in plan", amount: activity.amount)
            }
            if let percent = activity.percent {
                let percentage = (percent / 100).formatted(.percent.precision(.fractionLength(0)))
                ProgressView(value: NSDecimalNumber(decimal: min(max(percent, 0), 100)).doubleValue, total: 100) {
                    EmptyView()
                } currentValueLabel: {
                    Text(percentage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .tint(category.category.progressTint)
                .accessibilityLabel("Percentage of plan")
                .accessibilityValue(percentage)
            }
        }
        .padding(.vertical, 4)
    }

    private var subcategories: some View {
        ForEach(Array(category.subcategories.enumerated()), id: \.offset) { _, activity in
            if let plan = activity.planned {
                Button {
                    edit(plan)
                } label: {
                    HStack {
                        subcategoryDetails(activity)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edit allocation")
                .disabled(!canEdit)
            } else {
                subcategoryDetails(activity)
            }
        }
    }

    private func subcategoryDetails(_ activity: SubcategoryActivity) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(activity.name).font(.subheadline.bold())
            if let plan = activity.planned {
                AmountRow(label: "Planned", amount: plan.expected)
                if plan.excludeFromBudget == true {
                    Text("Excluded from totals").font(.caption).foregroundStyle(.secondary)
                }
            }
            AmountRow(label: "Recorded", amount: activity.actual)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct AmountRow: View {
    let label: String
    let amount: Decimal
    var highlightNegative = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(label).foregroundStyle(.secondary).fixedSize()
                Spacer()
                amountText.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(label).foregroundStyle(.secondary)
                amountText
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var amountText: some View {
        Text(formatMoney(amount))
            .fontWeight(.semibold)
            .monospacedDigit()
            .foregroundStyle(highlightNegative && amount < 0 ? Color.red : Color.primary)
    }
}

private struct TransactionSummary: View {
    let transaction: TransactionRow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            AmountRow(label: transaction.subcategory, amount: transaction.amount)
            Text("\(transaction.category.rawValue) · \(transaction.date)")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let note = transaction.note, !note.isEmpty {
                Text(note).font(.subheadline)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

private func formatMoney(_ amount: Decimal) -> String {
    amount.formatted(.currency(code: "USD").locale(Locale(identifier: "en-US")))
}

private extension BudgetCategory {
    var progressTint: Color {
        // The category palette from the web's constants.ts.
        let rgb: UInt32 = switch self {
        case .income: 0x00754A
        case .expenses: 0xC0563B
        case .bills: 0xC08A2D
        case .savings: 0x2F7E92
        case .investments: 0x77852E
        case .debts: 0x9E3B32
        }
        return Color(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}
