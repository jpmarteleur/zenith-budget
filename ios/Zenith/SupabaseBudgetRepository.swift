import Foundation
import Supabase
import ZenithDomain

struct BudgetMonth: Sendable {
    var subcategories: Subcategories
    var transactions: [TransactionRow]

    var totals: BudgetTotals {
        BudgetCalculator.calculate(subcategories: subcategories, transactions: transactions.map(\.details))
    }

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

    var details: TransactionDetails {
        TransactionDetails(date: date, category: category, subcategory: subcategory, amount: amount, note: note ?? "")
    }
}

protocol BudgetRepository: Sendable {
    func load(month: String, userID: UUID) async throws -> BudgetMonth?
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

    private struct TransactionInsert: Encodable {
        let details: TransactionDetails
        let userID: UUID
        let month: String

        enum CodingKeys: String, CodingKey { case userID = "user_id", month }

        func encode(to encoder: any Encoder) throws {
            try details.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(userID, forKey: .userID)
            try container.encode(month, forKey: .month)
        }
    }

    private struct ReturnedID: Decodable {
        let id: UUID
    }

    private static let transactionFields = "id,date,category,subcategory,amount,note"

    private struct DuplicateBudget: LocalizedError {
        var errorDescription: String? { "More than one budget exists for this month. The totals are unavailable." }
    }

    func load(month: String, userID: UUID) async throws -> BudgetMonth? {
        guard let budget = try await loadBudget(month: month, userID: userID) else { return nil }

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

        transactions.sort { $0.date > $1.date }
        return BudgetMonth(subcategories: budget.subcategories, transactions: transactions)
    }

    private func loadBudget(month: String, userID: UUID) async throws -> BudgetRow? {
        let session = try await client.auth.session
        guard session.user.id == userID else { throw CancellationError() }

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

    private func write<Row: Decodable>(_ query: PostgrestTransformBuilder, action: String, userID: UUID) async throws -> [Row] {
        guard client.auth.currentUser?.id == userID, !Task.isCancelled else {
            throw TransactionWriteFailure(message: "The session changed. Reload activity before making changes.", requiresReload: true)
        }
        do {
            let rows: [Row] = try await query.retry(enabled: false).execute().value
            try confirmOwner(userID)
            return rows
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
