import Foundation
import Testing
@testable import ZenithDomain

struct DailyBalanceTests {
    @Test func chartFollowsRecordedBudgetAcrossGapsAndExclusions() {
        var plan = Subcategories()
        plan[.expenses] = [.init(id: "1", name: "Work", expected: 0, excludeFromBudget: true)]
        let entries: [TransactionDetails] = [
            .init(date: "2028-02-04", category: .savings, subcategory: "Savings", amount: 75, note: ""),
            .init(date: "2028-02-02", category: .expenses, subcategory: "Work", amount: 100, note: ""),
            .init(date: "2028-02-02", category: .income, subcategory: "Salary", amount: 50, note: ""),
            .init(date: "2028-02-02", category: .expenses, subcategory: "Refund", amount: -2, note: "")
        ]
        func balances(_ today: String) -> [Decimal] {
            BudgetCalculator.dailyBalances(month: "2028-02", today: today, subcategories: plan, transactions: entries)
        }
        #expect(balances("2028-02-03") == [0, 52, 52, -23])
        #expect(balances("2028-02-05") == [0, 52, 52, -23, -23])
        let past = balances("2028-03-01")
        #expect(past.count == 29)
        #expect(past.last == BudgetCalculator.calculate(subcategories: plan, transactions: entries).remainingToSpend)
    }
}
