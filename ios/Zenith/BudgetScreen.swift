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
            MonthContent(month: month, userID: userID, repository: repository)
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
    @State private var state = LoadState.loading
    @State private var isFetching = false

    private enum LoadState {
        case loading, absent, failed, loaded(BudgetMonth)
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
                monthList(budget).refreshable { await load() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .task { await load() }
    }

    private func load() async {
        guard !isFetching else { return }
        isFetching = true
        defer { isFetching = false }
        do {
            let budget = try await repository.load(month: month, userID: userID)
            try Task.checkCancellation()
            state = budget.map(LoadState.loaded) ?? .absent
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { state = .failed }
        }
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
        List {
            Section("This month") {
                let remaining = budget.totals.remainingToBudget
                let shownRemaining = BudgetCalculator.planStatus(remaining) == .allocated ? 0 : remaining
                AmountRow(label: "Remaining to allocate", amount: shownRemaining, highlightNegative: true)
                AmountRow(label: "Remaining to spend", amount: budget.totals.remainingToSpend, highlightNegative: true)
            }
            Section("Categories") {
                ForEach(budget.totals.categories, id: \.category) { category in
                    CategorySummary(category: category)
                }
            }
            Section("Transactions") {
                if budget.transactions.isEmpty {
                    Text("No transactions this month.").foregroundStyle(.secondary)
                } else {
                    ForEach(budget.transactions) { transaction in
                        TransactionSummary(transaction: transaction)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}

private struct CategorySummary: View {
    let category: CategoryTotals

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
        }
    }
}

private struct AmountRow: View {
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
