import Foundation
import Supabase
import ZenithDomain

struct BudgetMonth: Sendable {
    let totals: BudgetTotals
    let transactions: [TransactionRow]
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
}

struct SupabaseBudgetRepository: BudgetRepository {
    let client: SupabaseClient

    private struct BudgetRow: Decodable {
        let subcategories: Subcategories
    }

    private struct DuplicateBudget: LocalizedError {
        var errorDescription: String? { "More than one budget exists for this month. The totals are unavailable." }
    }

    func load(month: String, userID: UUID) async throws -> BudgetMonth? {
        let session = try await client.auth.session
        guard session.user.id == userID else { throw CancellationError() }

        let budgets: [BudgetRow] = try await client.from("budgets")
            .select("subcategories")
            .eq("user_id", value: userID)
            .eq("month", value: month)
            .limit(2)
            .execute().value
        try confirmOwner(userID)
        guard let budget = budgets.first else { return nil }
        guard budgets.count == 1 else { throw DuplicateBudget() }

        var transactions: [TransactionRow] = []
        var cursor: UUID?
        while true {
            let query = client.from("transactions")
                .select("id,date,category,subcategory,amount,note")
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
        let totals = BudgetCalculator.calculate(subcategories: budget.subcategories, transactions: transactions.map(\.details))
        return BudgetMonth(totals: totals, transactions: transactions)
    }

    private func confirmOwner(_ userID: UUID) throws {
        try Task.checkCancellation()
        guard client.auth.currentUser?.id == userID else { throw CancellationError() }
    }
}
