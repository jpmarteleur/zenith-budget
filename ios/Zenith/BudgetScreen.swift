import SwiftUI
import ZenithDomain

struct BudgetScreen: View {
    let userID: UUID
    let repository: any BudgetRepository
    let session: SessionModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var month = MonthMath.currentMonthKey()
    @State private var confirmSignOut = false

    var body: some View {
        NavigationStack {
            MonthContent(month: month, userID: userID, repository: repository, session: session)
                .id(month)
                .navigationTitle(monthTitle)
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
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { month = MonthMath.currentMonthKey() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            month = MonthMath.currentMonthKey()
        }
    }

    private var monthTitle: String {
        let parts = month.split(separator: "-")
        let names = DateFormatter().standaloneMonthSymbols ?? []
        guard parts.count == 2, let index = Int(parts[1]), names.indices.contains(index - 1) else { return month }
        return "\(names[index - 1]) \(parts[0])"
    }
}

private struct MonthContent: View {
    let month: String
    let userID: UUID
    let repository: any BudgetRepository
    let session: SessionModel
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

        var id: String {
            switch self {
            case .transaction(let mode): mode.original?.id.uuidString ?? "new-transaction"
            case .allocation(let category, let item): "\(category.rawValue):\(item.id)"
            }
        }
    }

    var body: some View {
        Group {
            switch state {
            case .loading:
                ProgressView("Loading budget…")
            case .absent:
                status("No budget for this month", icon: "calendar", detail: "Create the month in Zenith on the web to see it here.")
            case .failed:
                status("Couldn’t load your budget", icon: "exclamationmark.circle", detail: "Check your connection and try again.")
            case .loaded(let budget):
                monthList(budget).refreshable { if editor == nil { await load() } }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .task { await load() }
        .sheet(item: $editor, onDismiss: clearFormError) { editor in
            if case .loaded(let budget) = state {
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
                }
            }
        }
    }

    private func load() async {
        guard !isFetching, !gate.isWriting else { return }
        isFetching = true
        reloadFailed = false
        defer { isFetching = false }
        do {
            let budget = try await repository.load(month: month, userID: userID)
            try Task.checkCancellation()
            if gate.requiresReload { editor = nil }
            gate.didReload()
            writeMessage = nil
            state = budget.map(LoadState.loaded) ?? .absent
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            if case .loaded = state { reloadFailed = true } else { state = .failed }
        }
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
            Button("Refresh") {
                state = .loading
                Task { await load() }
            }
            .buttonStyle(.bordered)
        }
    }

    private func monthList(_ budget: BudgetMonth) -> some View {
        let totals = budget.totals
        return List {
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
