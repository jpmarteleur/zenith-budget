import SwiftUI
import ZenithDomain

struct BudgetScreen: View {
    let userID: UUID
    let repository: any BudgetRepository
    let session: SessionModel
    @State private var selectedTab = MonthTab.overview
    @State private var query = ""
    @State private var filterCategory: BudgetCategory?
    @State private var calendarVisible = false
    @State private var selectedDate: String?
    @State private var showList = false
    @State private var selectedCategory: BudgetCategory?
    @State private var confirmSignOut = false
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
        // One account-scoped load and editor lifecycle, independent of tab selection.
        TabView(selection: barSelection) {
            ForEach(MonthTab.allCases, id: \.self) { tab in
                Tab(tab.rawValue, systemImage: tab.symbol, value: MonthBarItem.tab(tab)) {
                    NavigationStack {
                        VStack(spacing: 0) {
                            header(for: tab)
                            content(for: tab)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .background(ZenithStyle.canvas)
                        .toolbar(.hidden, for: .navigationBar)
                        .navigationDestination(item: tab == .budget ? $selectedCategory : .constant(nil)) { category in
                            categoryDetail(category)
                        }
                    }
                }
            }
            Tab(value: MonthBarItem.add, role: .separatedAction) {
                // Never shown: choosing Add opens the entry sheet and keeps the current tab.
                Color.clear
            } label: {
                // An original-colour image keeps the glyph mint instead of the bar's grey.
                Label { Text("Add transaction") } icon: { Image(uiImage: Self.addGlyph) }
            }
            .disabled(!canAdd)
        }
        .onChange(of: month) {
            selectedDate = nil
            query = ""
            filterCategory = nil
        }
        .preferredColorScheme(.dark)
        .tint(ZenithStyle.accent)
        .onChange(of: scenePhase, initial: true) { _, phase in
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

    private static let addGlyph: UIImage = {
        let config = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        let image = UIImage(systemName: "plus", withConfiguration: config) ?? UIImage()
        return image.withTintColor(UIColor(ZenithStyle.accent), renderingMode: .alwaysOriginal)
    }()

    private var barSelection: Binding<MonthBarItem> {
        Binding {
            .tab(selectedTab)
        } set: { item in
            switch item {
            case .tab(let tab):
                guard tab != selectedTab else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                selectedTab = tab
            case .add:
                guard canAdd, editor == nil else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                editor = .transaction(.add)
            }
        }
    }

    @ViewBuilder
    private func budgetEditor(_ editor: MonthEditor, budget: BudgetMonth) -> some View {
        switch editor {
        case .transaction(let mode):
            TransactionEditor(
                mode: mode, month: month, subcategories: budget.subcategories,
                initialDay: selectedTab == .activity && calendarVisible ? activityDay : nil,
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

    private func header(for tab: MonthTab) -> some View {
        HStack(spacing: ZenithStyle.gap) {
            if tab != .overview {
                Text(tab.rawValue).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            monthMenu(prominent: tab == .overview)
            if tab == .overview {
                Spacer(minLength: 0)
                Menu {
                    Section(session.email ?? "Signed in") {
                        Button("Sign out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                            confirmSignOut = true
                        }
                        .disabled(session.signingOut)
                    }
                } label: {
                    Image(systemName: "person.crop.circle").font(.title2).foregroundStyle(ZenithStyle.accent)
                        .frame(width: 44, height: 44)
                }
                .tint(.red)
                .accessibilityLabel("Account")
                // Attached to the account button so iOS presents it from there.
                .confirmationDialog("Sign out of Zenith on this iPhone?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                    Button("Sign out", role: .destructive) { Task { await session.signOut() } }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("You'll need to sign in again to see your budget.")
                }
            }
        }
        .padding(.horizontal, ZenithStyle.pageInset)
        .padding(.top, 6)
    }

    private func monthMenu(prominent: Bool) -> some View {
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
            HStack(spacing: ZenithStyle.compact) {
                monthTitle(prominent: prominent)
                    .font(prominent ? .title2.weight(.semibold) : .subheadline.weight(.medium))
                    .multilineTextAlignment(prominent ? .leading : .trailing)
                    .minimumScaleFactor(0.8)
                    .accessibilityLabel("Budget months, \(budgetMonthLabel(month))")
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(prominent ? ZenithStyle.ink : ZenithStyle.accent)
            .frame(minHeight: 44)
        }
        .disabled(!canWrite)
    }

    /// Overview shows the month in full weight and the year lighter, as in the Daily study.
    private func monthTitle(prominent: Bool) -> Text {
        let label = budgetMonthLabel(month)
        var title = AttributedString(label)
        if prominent, let space = title.characters.lastIndex(of: " ") {
            title[space...].foregroundColor = ZenithStyle.secondary
            title[space...].font = .title2.weight(.regular)
        }
        return Text(title)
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
                    .foregroundStyle(ZenithStyle.canvas)
            }
            Button("Refresh") {
                Task { await load(allowAuto: true) }
            }
            .buttonStyle(.bordered)
            .disabled(isFetching || gate.isWriting)
        }
    }

    private var activityDay: String {
        if let selectedDate, MonthMath.contains(date: selectedDate, in: month) { return selectedDate }
        return today.hasPrefix(month) ? today : MonthMath.monthDayToDate(month, day: 1)
    }

    private var canAdd: Bool {
        guard case .loaded = state else { return false }
        return canWrite
    }

    @ViewBuilder
    private func content(for tab: MonthTab) -> some View {
        switch state {
        case .loading:
            ProgressView("Loading budget…")
        case .absent:
            status("No budget for this month", icon: "calendar", detail: activityMessage ?? "Create a budget to start planning this month.")
        case .failed:
            status("Couldn’t load your budget", icon: "exclamationmark.circle", detail: activityMessage ?? "Check your connection and try again.")
        case .loaded(let budget):
            List {
                monthRows(for: tab, budget: budget)
                    .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .refreshable { if editor == nil { await load(allowAuto: true) } }
        }
    }

    @ViewBuilder
    private func monthRows(for tab: MonthTab, budget: BudgetMonth) -> some View {
        notices
        switch tab {
        case .overview:
            let totals = budget.totals
            OverviewSummary(totals: totals, month: month, balances: BudgetCalculator.dailyBalances(
                month: month, today: today, subcategories: budget.subcategories,
                transactions: budget.transactions.map(\.details)
            ))
            .id(month)
            .listRowInsets(ZenithStyle.rowInsets(top: 8, bottom: 4))
            .listRowSeparator(.hidden)
            recurringRow(applied: budget.appliedRuleIDs)
            sectionTitle("Recent activity", showAll: budget.transactions.count > 2)
            transactions(budget.transactions.prefix(2))
            AmountRow(label: "Remaining to allocate", amount: totals.allocationBalance, highlightNegative: true)
                .padding(.vertical, ZenithStyle.compact)
                .listRowInsets(ZenithStyle.rowInsets(top: 8, bottom: 8))
                .listRowSeparator(.hidden)
        case .activity:
            SegmentSwitch(selection: $calendarVisible, segments: [
                .init(value: false, title: "List", symbol: "list.bullet"),
                .init(value: true, title: "Calendar", symbol: "calendar"),
            ])
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Activity view")
            .listRowSeparator(.hidden)
            if calendarVisible {
                let applied = budget.appliedRuleIDs
                let pending = (rules ?? []).filter { !applied.contains($0.ruleID) }
                ActivityCalendar(month: month, day: activityDay, rows: budget.transactions,
                                 pending: pending,
                                 select: { selectedDate = $0 })
                    .listRowSeparator(.hidden)
                let rows = budget.transactions.filter { $0.date == activityDay }
                // The daily net counts recorded transactions only, not scheduled ones.
                let net = rows.reduce(Decimal.zero) { $0 + ($1.category == .income ? $1.amount : -$1.amount) }
                HStack(alignment: .firstTextBaseline) {
                    Text((activityDay == today ? "Today, " : "") + shortBudgetDate(activityDay))
                        .font(ZenithStyle.sectionTitle)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: ZenithStyle.gap)
                    if !rows.isEmpty {
                        Text("Net \(net < 0 ? "−" : "")\(formatMoney(net.magnitude))")
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(ZenithStyle.secondary)
                    }
                }
                .listRowSeparator(.hidden)
                ForEach(pending.filter { $0.date(in: month) == activityDay }) { rule in
                    Button {
                        editor = .recurring
                    } label: {
                        ScheduledSummary(rule: rule, due: activityDay <= today)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(ZenithStyle.rowInsets(top: 6, bottom: 6))
                    .listRowSeparator(.hidden)
                    .disabled(!canWrite)
                }
                if rows.isEmpty {
                    Text("No recorded transactions this day.").foregroundStyle(ZenithStyle.secondary)
                } else {
                    transactions(rows[...])
                }
            } else {
                ActivityFilters(query: $query, category: $filterCategory)
                    .listRowSeparator(.hidden)
                let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
                let matches = budget.transactions.filter { row in
                    guard filterCategory == nil || row.category == filterCategory else { return false }
                    guard !search.isEmpty else { return true }
                    return [row.note ?? "", row.subcategory, row.category.rawValue, row.date,
                            shortBudgetDate(row.date), formatMoney(row.amount), NSDecimalNumber(decimal: row.amount).stringValue]
                        .contains { $0.localizedCaseInsensitiveContains(search) }
                }
                if matches.isEmpty && (!search.isEmpty || filterCategory != nil) {
                    ContentUnavailableView {
                        Label("No matching transactions", systemImage: "magnifyingglass")
                    } actions: {
                        Button("Clear filters") {
                            query = ""
                            filterCategory = nil
                        }
                    }
                    .listRowSeparator(.hidden)
                } else {
                    transactions(matches[...])
                }
            }
        case .budget:
            let totals = budget.totals
            AllocationSummary(totals: totals)
                .listRowInsets(ZenithStyle.rowInsets(top: 8, bottom: 8))
            CategoryHeader(categories: totals.categories, showList: $showList)
            if showList {
                ForEach(totals.categories, id: \.category) { category in
                    CategorySummary(category: category, canEdit: canWrite) { item in
                        editor = .allocation(category.category, item)
                    }
                }
            } else {
                CategoryTiles(categories: totals.categories) { selectedCategory = $0 }
                    .listRowInsets(ZenithStyle.rowInsets(top: 10, bottom: 10))
                    .listRowSeparator(.hidden)
            }
        }
    }

    @ViewBuilder
    private func categoryDetail(_ category: BudgetCategory) -> some View {
        if case .loaded(let budget) = state,
           let totals = budget.totals.categories.first(where: { $0.category == category }) {
            List {
                notices
                CategorySummary(category: totals, canEdit: canWrite, expanded: true) { item in
                    editor = .allocation(category, item)
                }
            }
            .navigationTitle(category.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
        }
    }

    @ViewBuilder
    private var notices: some View {
        if let monthNotice { Text(monthNotice).foregroundStyle(ZenithStyle.secondary) }
        if let activityMessage, gate.requiresReload || reloadFailed {
            Label(activityMessage, systemImage: "exclamationmark.circle")
            Button("Reload activity") { Task { await load() } }
                .disabled(isFetching || gate.isWriting)
        }
    }

    private func sectionTitle(_ title: String, showAll: Bool = false) -> some View {
        HStack {
            Text(title).font(ZenithStyle.sectionTitle).accessibilityAddTraits(.isHeader)
            Spacer()
            if showAll {
                Button { selectedTab = .activity } label: {
                    Text("See all").frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
        }
        .listRowInsets(ZenithStyle.rowInsets(top: 6, bottom: 0))
        .listRowSeparator(.hidden)
    }

    @ViewBuilder
    private func recurringRow(applied: Set<String>) -> some View {
        if let rules {
            if !rules.isEmpty {
                Button {
                    editor = .recurring
                } label: {
                    RecurringSummary(rules: rules, applied: applied, month: month, today: today)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Recurring")
                .listRowInsets(ZenithStyle.rowInsets(top: 14, bottom: 8))
                .listRowSeparator(.hidden)
                .disabled(!canWrite)
            }
        } else {
            Button("Reload recurring rules", systemImage: "arrow.clockwise") { Task { await load() } }
                .disabled(!canWrite)
        }
    }

    @ViewBuilder
    private func transactions(_ rows: ArraySlice<TransactionRow>) -> some View {
        if rows.isEmpty {
            Text("No transactions this month.").foregroundStyle(ZenithStyle.secondary)
            Button("Add first transaction", systemImage: "plus.circle.fill") {
                editor = .transaction(.add)
            }
            .disabled(!canWrite)
        } else {
            ForEach(rows) { transaction in
                Button {
                    editor = .transaction(.edit(transaction))
                } label: {
                    TransactionSummary(transaction: transaction)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowInsets(ZenithStyle.rowInsets(top: 6, bottom: 6))
                .listRowSeparator(.hidden)
                .accessibilityHint("Edit or delete transaction")
                .disabled(!canWrite)
            }
        }
    }
}
