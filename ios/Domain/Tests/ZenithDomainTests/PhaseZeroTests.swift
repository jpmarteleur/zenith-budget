import Foundation
import Testing
@testable import ZenithDomain

struct PhaseZeroTests {
    @Test func F1_monthTotals() throws {
        struct Expected: Decodable {
            let expectedAmounts: [String: Decimal]
            let actualAmounts: [String: Decimal]
            let remainingToBudget: Decimal
            let remainingToSpend: Decimal
        }
        let test: Fixture<BudgetInputs, Expected> = try fixture("F1")
        let totals = test.inputs.totals
        #expect(Dictionary(uniqueKeysWithValues: totals.categories.map { ($0.category.rawValue, $0.expected) }) == test.expected.expectedAmounts)
        #expect(Dictionary(uniqueKeysWithValues: totals.categories.map { ($0.category.rawValue, $0.actual) }) == test.expected.actualAmounts)
        #expect(totals.remainingToBudget == test.expected.remainingToBudget)
        #expect(totals.remainingToSpend == test.expected.remainingToSpend)
    }

    @Test func F2_excludedSubcategory() throws {
        struct Expected: Decodable {
            let expectedExpenses: Decimal
            let actualExpenses: Decimal
            let actualsBySubcategoryExpenses: [String: Decimal]
            let remainingToBudget: Decimal
            let remainingToSpend: Decimal
        }
        let test: Fixture<BudgetInputs, Expected> = try fixture("F2")
        let totals = test.inputs.totals
        let expenses = try #require(totals.categories.first { $0.category == .expenses })
        #expect(expenses.expected == test.expected.expectedExpenses)
        #expect(expenses.actual == test.expected.actualExpenses)
        #expect(Dictionary(uniqueKeysWithValues: expenses.subcategories.map { ($0.name, $0.actual) }) == test.expected.actualsBySubcategoryExpenses)
        #expect(totals.remainingToBudget == test.expected.remainingToBudget)
        #expect(totals.remainingToSpend == test.expected.remainingToSpend)
    }

    @Test func F3_historicalSubcategory() throws {
        struct Expected: Decodable {
            let actualExpenses: Decimal
            let actualsBySubcategoryExpenses: [String: Decimal]
        }
        let test: Fixture<BudgetInputs, Expected> = try fixture("F3")
        let expenses = try #require(test.inputs.totals.categories.first { $0.category == .expenses })
        #expect(expenses.actual == test.expected.actualExpenses)
        let historical = expenses.subcategories.filter { $0.planned == nil }
        #expect(Dictionary(uniqueKeysWithValues: historical.map { ($0.name, $0.actual) }) == test.expected.actualsBySubcategoryExpenses)
    }

    @Test func F4_clampDay() throws {
        struct Expected: Decodable { let dates: [String] }
        let test: Fixture<Cases<DateCase>, Expected> = try fixture("F4")
        #expect(test.inputs.cases.map { MonthMath.monthDayToDate($0.month, day: $0.day_of_month) } == test.expected.dates)
    }

    @Test func F5_dueDate() throws {
        struct Expected: Decodable { let due: [Bool] }
        let test: Fixture<Cases<DateCase>, Expected> = try fixture("F5")
        let actual = try test.inputs.cases.map {
            MonthMath.isDue(on: $0.month, day: $0.day_of_month, today: try #require($0.today))
        }
        #expect(actual == test.expected.due)
    }

    @Test func F6_sourceMonth() throws {
        struct Inputs: Decodable {
            struct Example: Decodable { let target: String; let source: String? }
            let availableMonths: [String]
            let cases: [Example]
        }
        struct Expected: Decodable { let resolved: [String] }
        let test: Fixture<Inputs, Expected> = try fixture("F6")
        let actual = test.inputs.cases.map {
            MonthMath.resolveSourceMonth(available: test.inputs.availableMonths, target: $0.target, source: $0.source)
        }
        #expect(actual == test.expected.resolved.map(Optional.some))
    }

    @Test func F7_copyBlankAndScratch() throws {
        struct Inputs: Decodable { let sourceSubcategories: Subcategories }
        struct Expected: Decodable { let copy: Subcategories; let blank: Subcategories; let scratch: Subcategories }
        let test: Fixture<Inputs, Expected> = try fixture("F7")
        #expect(MonthPlan.subcategories(for: .copy, source: test.inputs.sourceSubcategories) == test.expected.copy)
        #expect(MonthPlan.subcategories(for: .blank, source: test.inputs.sourceSubcategories) == test.expected.blank)
        #expect(MonthPlan.subcategories(for: .scratch, source: test.inputs.sourceSubcategories) == test.expected.scratch)

        let plan = MonthPlan.subcategories(for: .copy, source: test.inputs.sourceSubcategories)
        let totals = BudgetCalculator.calculate(subcategories: plan, transactions: [])
        #expect(totals.remainingToBudget == 4_500)
        #expect(totals.remainingToSpend == 0)
        #expect(totals.categories.allSatisfy { $0.actual == 0 })
    }

    @Test func F8_recurringSubcategoryBackfill() throws {
        struct Inputs: Decodable { let subcategories: Subcategories; let items: [RecurringEngine.Item] }
        struct Expected: Decodable { let resolvedSubcategories: [String]; let created: Bool; let streamingExpected: Decimal }
        let test: Fixture<Inputs, Expected> = try fixture("F8")
        let result = RecurringEngine.backfill(subcategories: test.inputs.subcategories, items: test.inputs.items) { "fixture-id" }
        #expect(result.items.map(\.subcategory) == test.expected.resolvedSubcategories)
        #expect(result.created == test.expected.created)
        #expect(result.subcategories[.expenses].first { $0.id == "fixture-id" }?.expected == test.expected.streamingExpected)
    }

    @Test func F9_duplicateAndPendingRules() throws {
        struct Inputs: Decodable { let existingRecurringIds: Set<String>; let itemRuleIds: [String]; let duplicateItemRuleIds: [String] }
        struct Expected: Decodable { let pendingRuleIds: [String]; let duplicateError: String; let emptyPendingIsSuccess: Bool }
        let test: Fixture<Inputs, Expected> = try fixture("F9")
        let applied = test.inputs.existingRecurringIds
        #expect(try RecurringEngine.pendingRuleIDs(test.inputs.itemRuleIds, applied: applied) == test.expected.pendingRuleIds)
        #expect(try RecurringEngine.pendingRuleIDs(test.inputs.itemRuleIds, applied: Set(test.inputs.itemRuleIds)).isEmpty == test.expected.emptyPendingIsSuccess)
        let duplicateError = #expect(throws: RecurringEngine.DuplicateSelection.self) {
            try RecurringEngine.pendingRuleIDs(test.inputs.duplicateItemRuleIds, applied: applied)
        }
        #expect(duplicateError?.localizedDescription == test.expected.duplicateError)
    }

    @Test func F10_advanceOnlyWatermark() throws {
        struct Inputs: Decodable { let month: String; let today: String; let watermark: Int; let rules: [RecurringEngine.Schedule]; let appliedRuleIds: Set<String> }
        struct Expected: Decodable { let dueRuleIds: [String]; let dueWhenInternetApplied: [String]; let watermarkAfterSuccess: Int }
        let test: Fixture<Inputs, Expected> = try fixture("F10")
        let input = test.inputs
        let due = RecurringEngine.dueRuleIDs(input.rules, month: input.month, today: input.today, watermark: input.watermark, applied: input.appliedRuleIds)
        let afterApplying = RecurringEngine.dueRuleIDs(input.rules, month: input.month, today: input.today, watermark: input.watermark, applied: input.appliedRuleIds.union(due))
        #expect(due == test.expected.dueRuleIds)
        #expect(afterApplying == test.expected.dueWhenInternetApplied)
        #expect(RecurringEngine.watermarkAfterSuccess(month: input.month, today: input.today, previous: input.watermark) == test.expected.watermarkAfterSuccess)
    }

    @Test func F11_transactionValidation() throws {
        struct Inputs: Decodable { let month: String; let cases: [TransactionValidation.Fields] }
        struct Expected: Decodable { let errors: [String?] }
        let test: Fixture<Inputs, Expected> = try fixture("F11")
        #expect(test.inputs.cases.map { TransactionValidation.inputError($0, month: test.inputs.month) } == test.expected.errors)
    }

    @Test func F12_parsedTransactionContract() throws {
        struct Expected: Decodable { let decoded: [TransactionValidation.Parsed?] }
        let test: Fixture<Cases<TransactionValidation.Fields>, Expected> = try fixture("F12")
        #expect(test.inputs.cases.map(TransactionValidation.decodeParsed) == test.expected.decoded)
    }

    @Test func F13_presentation() throws {
        struct Inputs: Decodable {
            struct Amounts: Decodable { let expected: Decimal; let actual: Decimal }
            let balances: [Decimal]
            let expenses: Amounts
            let savings: Amounts
        }
        struct Expected: Decodable {
            let planStatus: [BudgetCalculator.PlanStatus]
            let expensesOver: ActivityExpectation
            let savingsGoal: ActivityExpectation
        }
        let test: Fixture<Inputs, Expected> = try fixture("F13")
        #expect(test.inputs.balances.map(BudgetCalculator.planStatus) == test.expected.planStatus)
        let expenses = BudgetCalculator.activity(category: .expenses, expected: test.inputs.expenses.expected, actual: test.inputs.expenses.actual)
        let savings = BudgetCalculator.activity(category: .savings, expected: test.inputs.savings.expected, actual: test.inputs.savings.actual)
        try checkActivity(expenses, test.expected.expensesOver)
        try checkActivity(savings, test.expected.savingsGoal)
    }

    @Test func F14_allocationBalance() throws {
        struct Inputs: Decodable {
            struct Example: Decodable { let category: BudgetCategory; let currentExpected: Decimal; let newExpected: Decimal; let excluded: Bool }
            let balance: Decimal
            let cases: [Example]
        }
        struct Expected: Decodable { let balances: [Decimal] }
        let test: Fixture<Inputs, Expected> = try fixture("F14")
        let actual = test.inputs.cases.map {
            let current = Subcategory(id: "fixture", name: "Allocation", expected: $0.currentExpected, excludeFromBudget: $0.excluded)
            return BudgetCalculator.planningBalance(afterEditing: test.inputs.balance, category: $0.category, current: current, expected: $0.newExpected, excluded: $0.excluded)
        }
        #expect(actual == test.expected.balances)
    }

    @Test func F15_writeDisposition() throws {
        struct Example: Decodable { let code: String?; let status: Int }
        struct Expected: Decodable {
            struct Result: Decodable { let retryable: Bool; let uncertain: Bool }
            let results: [Result]
        }
        let test: Fixture<Cases<Example>, Expected> = try fixture("F15")
        #expect(test.inputs.cases.count == test.expected.results.count)
        for (example, expected) in zip(test.inputs.cases, test.expected.results) {
            let result = WriteDisposition.classify(code: example.code, status: example.status)
            #expect(result.retryable == expected.retryable)
            #expect(result.uncertain == expected.uncertain)
        }
    }

    @Test func currentMonthUsesThePhoneTimeZone() throws {
        let boundary = Date(timeIntervalSince1970: 1_798_761_600) // New Year 2027 in UTC.
        let chicago = try #require(TimeZone(identifier: "America/Chicago"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        #expect(MonthMath.todayKey(at: boundary, timeZone: chicago) == "2026-12-31")
        #expect(MonthMath.currentMonthKey(at: boundary, timeZone: tokyo) == "2027-01")
    }
}

private struct Fixture<Input: Decodable, Expected: Decodable>: Decodable {
    let inputs: Input
    let expected: Expected
}

private func fixture<Input: Decodable, Expected: Decodable>(_ id: String) throws -> Fixture<Input, Expected> {
    let url = try #require(Bundle.module.url(forResource: "zenith-fase0-fixtures", withExtension: "json"))
    let decoder = JSONDecoder()
    decoder.userInfo[FixtureFile<Input, Expected>.idKey] = id
    return try decoder.decode(FixtureFile<Input, Expected>.self, from: Data(contentsOf: url)).fixture
}

private struct FixtureFile<Input: Decodable, Expected: Decodable>: Decodable {
    static var idKey: CodingUserInfoKey { CodingUserInfoKey(rawValue: "fixtureID")! }
    let fixture: Fixture<Input, Expected>

    enum CodingKeys: String, CodingKey { case fixtures, id }

    init(from decoder: any Decoder) throws {
        let id = try #require(decoder.userInfo[Self.idKey] as? String)
        let file = try decoder.container(keyedBy: CodingKeys.self)
        var fixtures = try file.nestedUnkeyedContainer(forKey: .fixtures)
        while !fixtures.isAtEnd {
            let row = try fixtures.superDecoder()
            let header = try row.container(keyedBy: CodingKeys.self)
            if try header.decode(String.self, forKey: .id) == id {
                fixture = try Fixture(from: row)
                return
            }
        }
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Missing fixture \(id)"))
    }
}

private struct BudgetInputs: Decodable {
    let subcategories: Subcategories
    let transactions: [TransactionDetails]

    var totals: BudgetTotals { BudgetCalculator.calculate(subcategories: subcategories, transactions: transactions) }
}

private struct Cases<Example: Decodable>: Decodable { let cases: [Example] }
private struct DateCase: Decodable { let month: String; let day_of_month: Double; let today: String? }

private struct ActivityExpectation: Decodable {
    let amount: Decimal
    let label: String
    let delta_cents: Decimal
    let verb: String
    let percent: Decimal
}

private func checkActivity(_ actual: BudgetCalculator.Activity, _ expected: ActivityExpectation) throws {
    #expect(actual.amount == expected.amount)
    #expect(actual.label == expected.label)
    #expect(actual.deltaCents == expected.delta_cents)
    #expect(actual.verb == expected.verb)
    var percent = try #require(actual.percent)
    // F13 records the percentage to two digits. The calculator retains the full value.
    var rounded = Decimal.zero
    NSDecimalRound(&rounded, &percent, 2, .plain)
    #expect(rounded == expected.percent)
}
