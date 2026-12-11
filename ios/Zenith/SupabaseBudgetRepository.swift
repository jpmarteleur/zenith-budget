import Foundation
import Supabase
import ZenithDomain

struct BudgetMonth: Sendable {
    var subcategories: Subcategories
    var transactions: [TransactionRow]

    var totals: BudgetTotals {
        BudgetCalculator.calculate(subcategories: subcategories, transactions: transactions.map(\.details))
    }

    var appliedRuleIDs: Set<String> { Set(transactions.compactMap(\.recurringID)) }

    mutating func record(_ transaction: TransactionRow) {
        if let index = transactions.firstIndex(where: { $0.id == transaction.id }) {
            transactions[index] = transaction
        } else {
            transactions.insert(transaction, at: 0)
        }
        transactions.sort { $0.date > $1.date }
    }
}

struct TransactionRow: Decodable, Identifiable, Sendable {
    let id: UUID
    let date: String
    let category: BudgetCategory
    let subcategory: String
    let amount: Decimal
    let note: String?
    let recurringID: String?

    enum CodingKeys: String, CodingKey {
        case id, date, category, subcategory, amount, note
        case recurringID = "recurring_id"
    }

    var details: TransactionDetails {
        TransactionDetails(date: date, category: category, subcategory: subcategory, amount: amount, note: note ?? "")
    }
}

protocol BudgetRepository: Sendable {
    func months(userID: UUID) async throws -> [String]
    func recurringRules(userID: UUID) async throws -> [RecurringEngine.Item]
    func load(month: String, userID: UUID) async throws -> BudgetMonth?
    func createMonth(_ month: String, mode: MonthPlan.Mode, source: String?, items: [RecurringEngine.Item], userID: UUID) async throws -> BudgetMonth
    func applyRecurring(_ items: [RecurringEngine.Item], month: String, userID: UUID) async throws -> BudgetMonth
    func prepareAddition(_ details: TransactionDetails, newAllocation: Decimal?, month: String, userID: UUID) async throws -> PreparedAddition
    func saveAllocation(category: BudgetCategory, original: Subcategory, expected: Decimal, excluded: Bool, month: String, userID: UUID) async throws -> Subcategories
    func insert(_ details: TransactionDetails, month: String, userID: UUID) async throws -> TransactionRow
    func update(_ details: TransactionDetails, id: UUID, month: String, userID: UUID) async throws -> TransactionRow
    func delete(id: UUID, month: String, userID: UUID) async throws
}

struct PreparedAddition: Sendable {
    let details: TransactionDetails
    let subcategories: Subcategories
    let createdSubcategory: Bool
}

struct TransactionWriteFailure: LocalizedError {
    let message: String
    var requiresReload = false

    var errorDescription: String? { message }
}

struct SupabaseBudgetRepository: BudgetRepository {
    let client: SupabaseClient

    private struct BudgetRow: Decodable {
        let id: UUID
        let subcategories: Subcategories
    }

    private struct BudgetUpdate: Encodable {
        let subcategories: Subcategories
    }

    private struct BudgetInsert: Encodable {
        let user_id: UUID
        let month: String
        let subcategories: Subcategories
    }

    private struct MonthKey: Decodable {
        let month: String
    }

    private struct TransactionInsert: Encodable {
        let details: TransactionDetails
        let userID: UUID
        let month: String
        var recurringID: String? = nil

        enum CodingKeys: String, CodingKey { case userID = "user_id", month, recurringID = "recurring_id" }

        func encode(to encoder: any Encoder) throws {
            try details.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(userID, forKey: .userID)
            try container.encode(month, forKey: .month)
            try container.encodeIfPresent(recurringID, forKey: .recurringID)
        }
    }

    private struct ReturnedID: Decodable {
        let id: UUID
    }

    private static let transactionFields = "id,date,category,subcategory,amount,note,recurring_id"

    private struct DuplicateBudget: LocalizedError {
        var errorDescription: String? { "More than one budget exists for this month. The totals are unavailable." }
    }

    func months(userID: UUID) async throws -> [String] {
        try await beginRead(userID)
        var months: [String] = []
        while true {
            let query = client.from("budgets").select("month").eq("user_id", value: userID)
            if let cursor = months.last { _ = query.lt("month", value: cursor) }
            let page: [MonthKey] = try await query.order("month", ascending: false).limit(500).execute().value
            try confirmOwner(userID)
            guard !page.isEmpty else { return months }
            months.append(contentsOf: page.map(\.month))
        }
    }

    func recurringRules(userID: UUID) async throws -> [RecurringEngine.Item] {
        try await beginRead(userID)
        var rules: [RecurringEngine.Item] = []
        while true {
            let query = client.from("recurring_transactions")
                .select("rule_id:id,category,subcategory,amount,note,day_of_month")
                .eq("user_id", value: userID).eq("active", value: true)
            if let cursor = rules.last?.ruleID { _ = query.gt("id", value: cursor) }
            let page: [RecurringEngine.Item] = try await query.order("id").limit(500).execute().value
            try confirmOwner(userID)
            guard page.allSatisfy(\.isValid) else {
                throw TransactionWriteFailure(message: "An active recurring rule has invalid details. Check the rule in Zenith on the web.")
            }
            guard !page.isEmpty else { return rules.sorted { $0.dayOfMonth < $1.dayOfMonth } }
            rules.append(contentsOf: page)
        }
    }

    func load(month: String, userID: UUID) async throws -> BudgetMonth? {
        guard let budget = try await loadBudget(month: month, userID: userID) else { return nil }
        let transactions = try await loadTransactions(month: month, userID: userID)
        return BudgetMonth(subcategories: budget.subcategories, transactions: transactions)
    }

    private func loadTransactions(month: String, userID: UUID) async throws -> [TransactionRow] {
        var transactions: [TransactionRow] = []
        var cursor: UUID?
        while true {
            let query = client.from("transactions")
                .select(Self.transactionFields)
                .eq("user_id", value: userID)
                .eq("month", value: month)
            if let cursor { _ = query.gt("id", value: cursor) }

            let page: [TransactionRow] = try await query.order("id").limit(500).execute().value
            try confirmOwner(userID)
            guard let last = page.last else { break }
            transactions.append(contentsOf: page)
            cursor = last.id
        }

        return transactions.sorted { $0.date > $1.date }
    }

    private func loadBudget(month: String, userID: UUID) async throws -> BudgetRow? {
        try await beginRead(userID)

        let budgets: [BudgetRow] = try await client.from("budgets")
            .select("id,subcategories")
            .eq("user_id", value: userID)
            .eq("month", value: month)
            .limit(2)
            .execute().value
        try confirmOwner(userID)
        guard let budget = budgets.first else { return nil }
        guard budgets.count == 1 else { throw DuplicateBudget() }
        return budget
    }

    func createMonth(_ month: String, mode: MonthPlan.Mode, source: String?, items: [RecurringEngine.Item], userID: UUID) async throws -> BudgetMonth {
        try validateRecurring(items, month: month)
        let sourcePlan: Subcategories
        if mode != .scratch, let source {
            guard let budget = try await loadBudget(month: source, userID: userID) else {
                throw TransactionWriteFailure(message: "The source month is no longer available. Reload months and choose a starting point.", requiresReload: true)
            }
            sourcePlan = budget.subcategories
        } else {
            sourcePlan = MonthPlan.subcategories(for: .scratch, source: Subcategories())
        }
        let plan = MonthPlan.subcategories(for: mode, source: sourcePlan)
        let backfill = RecurringEngine.backfill(subcategories: plan, items: items)
        let query = try client.from("budgets")
            .insert(BudgetInsert(user_id: userID, month: month, subcategories: backfill.subcategories))
            .select("id,subcategories")
        let rows: [BudgetRow]
        do {
            rows = try await write(query, action: "the month was created", userID: userID, reportUniqueConflict: true)
        } catch is RecurringEngine.UniqueConflict {
            throw TransactionWriteFailure(message: "This month may already exist. Reload to check the saved budget.", requiresReload: true)
        }
        guard rows.count == 1, let saved = rows.first, saved.subcategories == backfill.subcategories else {
            throw uncertain("the month was created")
        }
        return BudgetMonth(subcategories: saved.subcategories, transactions: [])
    }

    func applyRecurring(_ items: [RecurringEngine.Item], month: String, userID: UUID) async throws -> BudgetMonth {
        try validateRecurring(items, month: month)
        guard let budget = try await loadBudget(month: month, userID: userID) else {
            throw TransactionWriteFailure(message: "This month is no longer available. Reload the budget.", requiresReload: true)
        }
        let original = try await loadTransactions(month: month, userID: userID)
        var updated = BudgetMonth(subcategories: budget.subcategories, transactions: original)
        let pending = Set(try RecurringEngine.pendingRuleIDs(items.map(\.ruleID), applied: updated.appliedRuleIDs))
        let backfill = RecurringEngine.backfill(subcategories: budget.subcategories, items: items.filter { pending.contains($0.ruleID) })
        if backfill.created {
            updated.subcategories = try await savePlan(backfill.subcategories, replacing: budget,
                action: "the recurring subcategories were added", month: month, userID: userID)
        }
        for item in backfill.items {
            let row = try await RecurringEngine.insertOnce(insert: {
                let values = TransactionInsert(details: item.transaction(in: month), userID: userID, month: month, recurringID: item.ruleID)
                let query = try client.from("transactions").insert(values).select(Self.transactionFields)
                let rows: [TransactionRow] = try await write(query, action: "the recurring transaction was added", userID: userID, reportUniqueConflict: true)
                guard rows.count == 1, let row = rows.first, row.recurringID == item.ruleID else {
                    throw uncertain("the recurring transaction was added")
                }
                return row
            }, findExisting: {
                let rows: [TransactionRow] = try await client.from("transactions").select(Self.transactionFields)
                    .eq("user_id", value: userID).eq("month", value: month).eq("recurring_id", value: item.ruleID)
                    .limit(2).execute().value
                try confirmOwner(userID)
                return rows.count == 1 ? rows.first : nil
            })
            updated.record(row)
        }
        return updated
    }

    private func validateRecurring(_ items: [RecurringEngine.Item], month: String) throws {
        guard MonthMath.contains(date: "\(month)-01", in: month), items.allSatisfy(\.isValid),
              items.allSatisfy({ $0.date(in: month) <= MonthMath.todayKey() }) else {
            throw TransactionWriteFailure(message: "Review the month, dates, and amounts before saving.")
        }
        _ = try RecurringEngine.pendingRuleIDs(items.map(\.ruleID), applied: [])
    }

    private func beginRead(_ userID: UUID) async throws {
        let session = try await client.auth.session
        guard session.user.id == userID else { throw CancellationError() }
    }

    func prepareAddition(_ details: TransactionDetails, newAllocation: Decimal?, month: String, userID: UUID) async throws -> PreparedAddition {
        let loaded: BudgetRow?
        do {
            loaded = try await loadBudget(month: month, userID: userID)
        } catch {
            throw TransactionWriteFailure(message: "Could not check this month’s subcategories. Reload activity and try again.", requiresReload: true)
        }
        guard let budget = loaded else {
            throw TransactionWriteFailure(message: "This budget month is no longer available. Reload activity.", requiresReload: true)
        }
        if let name = TransactionValidation.existingSubcategory(for: details, in: budget.subcategories) {
            return PreparedAddition(details: details.withSubcategory(name), subcategories: budget.subcategories, createdSubcategory: false)
        }
        guard let newAllocation else {
            throw TransactionWriteFailure(message: "This subcategory is no longer in the plan. Reload activity to see the current options.", requiresReload: true)
        }

        let name = details.subcategory.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = Subcategory(id: UUID().uuidString.lowercased(), name: name, expected: newAllocation)
        var plan = budget.subcategories
        plan[details.category].append(entry)

        let saved = try await savePlan(plan, replacing: budget, action: "the new subcategory was saved", month: month, userID: userID)
        return PreparedAddition(details: details.withSubcategory(name), subcategories: saved, createdSubcategory: true)
    }

    func saveAllocation(
        category: BudgetCategory, original: Subcategory, expected: Decimal, excluded: Bool, month: String, userID: UUID
    ) async throws -> Subcategories {
        guard expected.isFinite else { throw TransactionWriteFailure(message: "Enter a valid planned amount.") }
        let loaded: BudgetRow?
        do {
            loaded = try await loadBudget(month: month, userID: userID)
        } catch {
            throw TransactionWriteFailure(message: "Could not check the current plan. Reload activity and try again.", requiresReload: true)
        }
        guard let budget = loaded,
              let index = budget.subcategories[category].firstIndex(where: { $0.id == original.id }),
              budget.subcategories[category][index] == original else {
            throw TransactionWriteFailure(message: "This allocation changed or is unavailable. Reload activity and check the current plan.", requiresReload: true)
        }

        var plan = budget.subcategories
        plan[category][index] = Subcategory(
            id: original.id, name: original.name, expected: expected, excludeFromBudget: excluded
        )
        return try await savePlan(plan, replacing: budget, action: "the allocation was saved", month: month, userID: userID)
    }

    private func savePlan(
        _ plan: Subcategories, replacing budget: BudgetRow, action: String, month: String, userID: UUID
    ) async throws -> Subcategories {
        // Only replace the plan if it still matches what we read. This also protects
        // fields the typed plan does not recognize from being overwritten.
        let previousPlan = String(decoding: try JSONEncoder().encode(budget.subcategories), as: UTF8.self)
        let query = try client.from("budgets")
            .update(BudgetUpdate(subcategories: plan))
            .eq("id", value: budget.id)
            .eq("user_id", value: userID)
            .eq("month", value: month)
            .eq("subcategories", value: previousPlan)
            .select("id,subcategories")
        let rows: [BudgetRow] = try await write(query, action: action, userID: userID)
        guard !rows.isEmpty else {
            throw TransactionWriteFailure(message: "The plan changed or is unavailable. Reload activity and check the current plan.", requiresReload: true)
        }
        guard rows.count == 1, let saved = rows.first, saved.id == budget.id, saved.subcategories == plan else {
            throw uncertain(action)
        }
        return saved.subcategories
    }

    func insert(_ details: TransactionDetails, month: String, userID: UUID) async throws -> TransactionRow {
        let query = try client.from("transactions")
            .insert(TransactionInsert(details: details, userID: userID, month: month))
            .select(Self.transactionFields)
        let rows: [TransactionRow] = try await write(query, action: "the transaction was saved", userID: userID)
        guard rows.count == 1, let row = rows.first else { throw uncertain("the transaction was saved") }
        return row
    }

    func update(_ details: TransactionDetails, id: UUID, month: String, userID: UUID) async throws -> TransactionRow {
        let query = try client.from("transactions")
            .update(details)
            .eq("id", value: id)
            .eq("user_id", value: userID)
            .eq("month", value: month)
            .select(Self.transactionFields)
        let rows: [TransactionRow] = try await write(query, action: "the transaction was saved", userID: userID)
        guard !rows.isEmpty else { throw unavailableTransaction() }
        guard rows.count == 1, let row = rows.first, row.id == id else { throw uncertain("the transaction was saved") }
        return row
    }

    func delete(id: UUID, month: String, userID: UUID) async throws {
        let query = client.from("transactions")
            .delete()
            .eq("id", value: id)
            .eq("user_id", value: userID)
            .eq("month", value: month)
            .select("id")
        let rows: [ReturnedID] = try await write(query, action: "the transaction was deleted", userID: userID)
        guard !rows.isEmpty else { throw unavailableTransaction() }
        guard rows.count == 1, rows.first?.id == id else { throw uncertain("the transaction was deleted") }
    }

    private func write<Row: Decodable>(_ query: PostgrestTransformBuilder, action: String, userID: UUID, reportUniqueConflict: Bool = false) async throws -> [Row] {
        guard client.auth.currentUser?.id == userID, !Task.isCancelled else {
            throw TransactionWriteFailure(message: "The session changed. Reload activity before making changes.", requiresReload: true)
        }
        do {
            let rows: [Row] = try await query.retry(enabled: false).execute().value
            try confirmOwner(userID)
            return rows
        } catch let error as PostgrestError where reportUniqueConflict && error.code == "23505" {
            throw RecurringEngine.UniqueConflict()
        } catch let error as PostgrestError where WriteDisposition.classify(code: error.code, status: 400).retryable {
            // The SDK creates PostgrestError from a non-success HTTP response.
            throw TransactionWriteFailure(message: "The server rejected the change. You can try again.")
        } catch {
            throw uncertain(action)
        }
    }

    private func unavailableTransaction() -> TransactionWriteFailure {
        TransactionWriteFailure(message: "The transaction is no longer available. Reload activity to verify.", requiresReload: true)
    }

    private func uncertain(_ action: String) -> TransactionWriteFailure {
        TransactionWriteFailure(message: "Could not confirm whether \(action). Reload activity and check the result before trying again.", requiresReload: true)
    }

    private func confirmOwner(_ userID: UUID) throws {
        try Task.checkCancellation()
        guard client.auth.currentUser?.id == userID else { throw CancellationError() }
    }
}
