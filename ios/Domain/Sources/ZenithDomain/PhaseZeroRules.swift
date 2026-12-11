import Foundation

// Pure rules from the Phase 0 contract.
public enum MonthPlan {
    public enum Mode: String, CaseIterable, Sendable { case copy, blank, scratch }

    public static func subcategories(for mode: Mode, source: Subcategories) -> Subcategories {
        switch mode {
        case .copy:
            return source
        case .scratch:
            var result = Subcategories()
            for category in BudgetCategory.allCases { result[category] = [] }
            return result
        case .blank:
            var result = Subcategories()
            for category in BudgetCategory.allCases {
                result[category] = source[category].map {
                    Subcategory(id: $0.id, name: $0.name, expected: 0, excludeFromBudget: $0.excludeFromBudget)
                }
            }
            return result
        }
    }
}

public enum RecurringEngine {
    public struct Item: Decodable, Identifiable, Sendable {
        public let ruleID: String
        public let category: BudgetCategory
        public fileprivate(set) var subcategory: String
        public let amount: Decimal
        public let note: String
        public let dayOfMonth: Int
        public var id: String { ruleID }

        public init(ruleID: String, category: BudgetCategory, subcategory: String, amount: Decimal, note: String, dayOfMonth: Int) {
            self.ruleID = ruleID
            self.category = category
            self.subcategory = subcategory
            self.amount = amount
            self.note = note
            self.dayOfMonth = dayOfMonth
        }

        public func withAmount(_ amount: Decimal) -> Self {
            Self(ruleID: ruleID, category: category, subcategory: subcategory, amount: amount, note: note, dayOfMonth: dayOfMonth)
        }

        public func date(in month: String) -> String { MonthMath.monthDayToDate(month, day: Double(dayOfMonth)) }

        public func transaction(in month: String) -> TransactionDetails {
            TransactionDetails(date: date(in: month), category: category, subcategory: subcategory, amount: amount, note: note)
        }

        public var isValid: Bool {
            UUID(uuidString: ruleID) != nil && !subcategory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && (1...31).contains(dayOfMonth) && amount.isFinite && amount >= 0
        }

        enum CodingKeys: String, CodingKey {
            case ruleID = "rule_id"
            case category, subcategory, amount, note
            case dayOfMonth = "day_of_month"
        }
    }

    struct Schedule: Decodable {
        let id: String
        let dayOfMonth: Int

        enum CodingKeys: String, CodingKey {
            case id
            case dayOfMonth = "day_of_month"
        }
    }

    public struct Backfill {
        public let subcategories: Subcategories
        public let items: [Item]
        public let created: Bool
    }

    struct DuplicateSelection: LocalizedError {
        var errorDescription: String? { "Select each recurring rule only once." }
    }

    public static func backfill(subcategories: Subcategories, items: [Item], makeID: () -> String = { UUID().uuidString.lowercased() }) -> Backfill {
        var updated = subcategories
        var created = false
        let resolved = items.map { item in
            var resolvedItem = item
            let name = item.subcategory.trimmingCharacters(in: .whitespacesAndNewlines)
            if let existing = updated[item.category].first(where: { $0.name.lowercased().utf8.elementsEqual(name.lowercased().utf8) }) {
                resolvedItem.subcategory = existing.name
            } else {
                updated[item.category].append(Subcategory(id: makeID(), name: name, expected: 0))
                resolvedItem.subcategory = name
                created = true
            }
            return resolvedItem
        }
        return Backfill(subcategories: updated, items: resolved, created: created)
    }

    public static func pendingRuleIDs(_ selected: [String], applied: Set<String>) throws -> [String] {
        guard Set(selected).count == selected.count, !selected.contains("") else { throw DuplicateSelection() }
        return selected.filter { !applied.contains($0) }
    }

    static func dueRuleIDs(_ active: [Schedule], month: String, today: String, watermark: Int, applied: Set<String>) -> [String] {
        guard MonthMath.contains(date: today, in: month) else { return [] }
        let lastDay = MonthMath.monthDayToDate(month, day: Double(watermark))
        return active.filter { rule in
            let due = MonthMath.monthDayToDate(month, day: Double(rule.dayOfMonth))
            return !applied.contains(rule.id) && due <= today && (watermark == 0 || due > lastDay)
        }.map(\.id)
    }

    public static func dueItems(_ active: [Item], month: String, today: String, watermark: Int, applied: Set<String>) -> [Item] {
        let schedules = active.map { Schedule(id: $0.ruleID, dayOfMonth: $0.dayOfMonth) }
        let due = Set(dueRuleIDs(schedules, month: month, today: today, watermark: watermark, applied: applied))
        return active.filter { due.contains($0.ruleID) }
    }

    public static func watermarkAfterSuccess(month: String, today: String, previous: Int) -> Int {
        guard MonthMath.contains(date: today, in: month), let day = Int(today.suffix(2)) else { return previous }
        return max(previous, day)
    }

    public struct UniqueConflict: Error {
        public init() {}
    }

    public static func insertOnce<Row: Sendable>(
        insert: () async throws -> Row, findExisting: () async throws -> Row?
    ) async throws -> Row {
        do {
            return try await insert()
        } catch let conflict as UniqueConflict {
            if let existing = try await findExisting() { return existing }
            throw conflict
        }
    }
}

public enum TransactionValidation {
    struct Fields: Decodable {
        let date: String?
        let amount: Decimal?
        let category: BudgetCategory?
        let subcategory: String?
        let note: String?

        enum CodingKeys: String, CodingKey { case date, amount, category, subcategory, note }

        init(_ details: TransactionDetails) {
            date = details.date
            amount = details.amount
            category = details.category
            subcategory = details.subcategory
            note = details.note
        }

        init(from decoder: any Decoder) throws {
            let raw = try decoder.container(keyedBy: CodingKeys.self)
            date = try? raw.decode(String.self, forKey: .date)
            amount = try? raw.decode(Decimal.self, forKey: .amount)
            category = try? raw.decode(BudgetCategory.self, forKey: .category)
            subcategory = try? raw.decode(String.self, forKey: .subcategory)
            note = try? raw.decode(String.self, forKey: .note)
        }
    }

    struct Parsed: Decodable, Equatable {
        let amount: Decimal
        let category: BudgetCategory
        let subcategory: String
        let note: String
    }

    static func inputError(_ fields: Fields, month: String) -> String? {
        guard let date = fields.date, MonthMath.contains(date: date, in: month) else { return "Choose a valid date within this budget month." }
        guard let amount = fields.amount, amount.isFinite else { return "Enter a valid amount." }
        guard fields.category != nil else { return "Choose a valid category." }
        guard let name = fields.subcategory, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "Choose or enter a subcategory." }
        guard fields.note != nil else { return "Enter a valid description." }
        return nil
    }

    public static func inputError(_ details: TransactionDetails, month: String) -> String? {
        inputError(Fields(details), month: month)
    }

    public static func parseAmount(_ input: String, locale: Locale) -> Decimal? {
        let separator = locale.decimalSeparator ?? "."
        let amount = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: separator, with: ".")
        guard amount.wholeMatch(of: /[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?/) != nil,
              let value = Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")), value.isFinite else { return nil }
        return value
    }

    public static func existingSubcategory(for details: TransactionDetails, in subcategories: Subcategories) -> String? {
        let key = details.subcategory.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().utf8
        return subcategories[details.category].first { $0.name.lowercased().utf8.elementsEqual(key) }?.name
    }

    public static func allowsEdit(_ details: TransactionDetails, original: TransactionDetails, in subcategories: Subcategories) -> Bool {
        (details.category == original.category && sameName(details.subcategory, original.subcategory))
            || subcategories[details.category].contains { sameName($0.name, details.subcategory) }
    }

    public static func sameName(_ first: String, _ second: String) -> Bool {
        first.utf8.elementsEqual(second.utf8)
    }

    static func decodeParsed(_ fields: Fields) -> Parsed? {
        guard let amount = fields.amount, amount.isFinite,
              let category = fields.category, let note = fields.note,
              let name = fields.subcategory?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return Parsed(amount: abs(amount), category: category, subcategory: name, note: note)
    }

    public static func parsedProposal(from data: Data, today: String) -> TransactionDetails? {
        guard let fields = try? JSONDecoder().decode(Fields.self, from: data),
              let parsed = decodeParsed(fields) else { return nil }
        return TransactionDetails(
            date: today, category: parsed.category, subcategory: parsed.subcategory,
            amount: parsed.amount, note: parsed.note
        )
    }
}

public enum WriteDisposition {
    case rejected, uncertain

    public static func classify(code: String?, status: Int) -> Self {
        // PostgreSQL can report an unknown transaction or statement outcome with a SQLSTATE.
        guard code != "08007", code != "40003",
              (400..<600).contains(status), let bytes = code?.utf8, bytes.count == 5,
              bytes.contains(where: { (48...57).contains($0) }),
              bytes.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) }) else { return .uncertain }
        return .rejected
    }

    public var retryable: Bool { self == .rejected }
    public var uncertain: Bool { self == .uncertain }
}
