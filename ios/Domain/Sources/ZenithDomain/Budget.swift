import Foundation

public enum BudgetCategory: String, CaseIterable, Codable, Sendable {
    case income = "Income"
    case expenses = "Expenses"
    case bills = "Bills"
    case savings = "Savings"
    case investments = "Investments"
    case debts = "Debts"

    public var goalVerb: String? {
        switch self {
        case .income: "received"
        case .savings: "saved"
        case .investments: "invested"
        case .expenses, .bills, .debts: nil
        }
    }
}

public struct Subcategory: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let expected: Decimal
    public let excludeFromBudget: Bool?

    public init(id: String, name: String, expected: Decimal, excludeFromBudget: Bool? = nil) {
        self.id = id
        self.name = name
        self.expected = expected
        self.excludeFromBudget = excludeFromBudget
    }
}

public struct Subcategories: Codable, Equatable, Sendable {
    private var values: [BudgetCategory: [Subcategory]]

    public init() {
        self.values = [:]
    }

    public init(from decoder: any Decoder) throws {
        let raw = try decoder.singleValueContainer().decode([String: [Subcategory]].self)
        self.values = try Dictionary(uniqueKeysWithValues: raw.map { key, value in
            guard let category = BudgetCategory(rawValue: key) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown budget category"))
            }
            return (category, value)
        })
    }

    public subscript(category: BudgetCategory) -> [Subcategory] {
        get { values[category, default: []] }
        set { values[category] = newValue }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) }))
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        BudgetCategory.allCases.allSatisfy { lhs[$0] == rhs[$0] }
    }
}

public struct TransactionDetails: Codable, Equatable, Sendable {
    public let date: String
    public let category: BudgetCategory
    public let subcategory: String
    public let amount: Decimal
    public let note: String

    public init(date: String, category: BudgetCategory, subcategory: String, amount: Decimal, note: String) {
        self.date = date
        self.category = category
        self.subcategory = subcategory
        self.amount = amount
        self.note = note
    }

    public func withSubcategory(_ name: String) -> Self {
        Self(date: date, category: category, subcategory: name, amount: amount, note: note)
    }
}

public struct SubcategoryActivity: Sendable {
    public let name: String
    public let planned: Subcategory?
    public let actual: Decimal
}

public struct CategoryTotals: Sendable {
    public let category: BudgetCategory
    public let expected: Decimal
    public let actual: Decimal
    public let subcategories: [SubcategoryActivity]
}

public struct BudgetTotals: Sendable {
    public let categories: [CategoryTotals]
    public let remainingToBudget: Decimal
    public let remainingToSpend: Decimal
}

public enum BudgetCalculator {
    public static func calculate(subcategories: Subcategories, transactions: [TransactionDetails]) -> BudgetTotals {
        let byCategory = Dictionary(grouping: transactions, by: \.category)
        let categories = BudgetCategory.allCases.map { category in
            let planned = subcategories[category]
            let expected = planned.reduce(Decimal.zero) { sum, item in
                sum + (item.excludeFromBudget == true ? 0 : item.expected)
            }

            // Compare names exactly as the web does, even when two spellings look identical.
            let plannedByName = Dictionary(planned.map { (Data($0.name.utf8), $0) }, uniquingKeysWith: { first, _ in first })
            var actualByName: [Data: Decimal] = [:]
            var historicalNames: [String] = []
            var actual = Decimal.zero
            for transaction in byCategory[category, default: []] {
                let name = Data(transaction.subcategory.utf8)
                let match = plannedByName[name]
                if match == nil && actualByName[name] == nil {
                    historicalNames.append(transaction.subcategory)
                }
                actualByName[name, default: 0] += transaction.amount
                if match?.excludeFromBudget != true {
                    actual += transaction.amount
                }
            }

            let plannedActivity = planned.map {
                SubcategoryActivity(name: $0.name, planned: $0, actual: actualByName[Data($0.name.utf8), default: 0])
            }
            let historicalActivity = historicalNames.map {
                SubcategoryActivity(name: $0, planned: nil, actual: actualByName[Data($0.utf8), default: 0])
            }
            return CategoryTotals(category: category, expected: expected, actual: actual, subcategories: plannedActivity + historicalActivity)
        }
        let income = categories.first { $0.category == .income }
        let outflows = categories.filter { $0.category != .income }
        return BudgetTotals(
            categories: categories,
            remainingToBudget: (income?.expected ?? 0) - outflows.reduce(0) { $0 + $1.expected },
            remainingToSpend: (income?.actual ?? 0) - outflows.reduce(0) { $0 + $1.actual }
        )
    }

    public enum PlanStatus: String, Decodable, Sendable {
        case allocated, available, overallocated
    }

    public struct Activity: Equatable, Sendable {
        public let amount: Decimal
        public let label: String
        public let deltaCents: Decimal
        public let verb: String
        public let percent: Decimal?
    }

    public static func planStatus(_ balance: Decimal) -> PlanStatus {
        if abs(balance) < Decimal(sign: .plus, exponent: -3, significand: 5) { return .allocated }
        return balance > 0 ? .available : .overallocated
    }

    public static func activity(category: BudgetCategory, expected: Decimal, actual: Decimal) -> Activity {
        let remaining = expected - actual
        let percent = expected > 0 ? actual / expected * 100 : nil
        if let goalVerb = category.goalVerb {
            return Activity(amount: actual, label: goalVerb, deltaCents: cents(actual) - cents(expected), verb: goalVerb, percent: percent)
        }
        let status = planStatus(remaining)
        return Activity(amount: status == .allocated ? 0 : abs(remaining), label: status == .overallocated ? "over" : "left", deltaCents: cents(remaining), verb: "used", percent: percent)
    }

    public static func planningBalance(afterEditing balance: Decimal, category: BudgetCategory, current: Subcategory?, expected: Decimal, excluded: Bool) -> Decimal {
        let previous = current?.excludeFromBudget == true ? 0 : (current?.expected ?? 0)
        let difference = (excluded ? 0 : expected) - previous
        return balance + (category == .income ? difference : -difference)
    }

    private static func cents(_ amount: Decimal) -> Decimal {
        // JavaScript Math.round sends exact half-cent ties toward positive infinity.
        var shifted = amount * 100 + Decimal(sign: .plus, exponent: -1, significand: 5)
        var rounded = Decimal.zero
        NSDecimalRound(&rounded, &shifted, 0, .down)
        return rounded
    }
}

extension BudgetCalculator {
    /// One remaining-to-spend value per local day. Include later recorded entries
    /// so the final point agrees with the full month's balance.
    public static func dailyBalances(month: String, today: String, subcategories: Subcategories,
                                     transactions: [TransactionDetails]) -> [Decimal] {
        guard !transactions.isEmpty, transactions.allSatisfy({ MonthMath.contains(date: $0.date, in: month) }) else {
            return []
        }
        let byDate = Dictionary(grouping: transactions, by: \.date)
        let last = min(MonthMath.monthDayToDate(month, day: 31), max(today, byDate.keys.max() ?? today))
        guard let count = Int(last.suffix(2)), count > 0 else { return [] }
        var balance = Decimal.zero
        return (1...count).map { day in
            let date = MonthMath.monthDayToDate(month, day: Double(day))
            if let entries = byDate[date] {
                balance += calculate(subcategories: subcategories, transactions: entries).remainingToSpend
            }
            return balance
        }
    }
}
