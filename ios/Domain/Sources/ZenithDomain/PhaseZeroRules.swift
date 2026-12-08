import Foundation

// Pure rules from the Phase 0 contract. The iOS app has no write or parsing client.
enum MonthPlan {
    enum Mode { case copy, blank, scratch }

    static func subcategories(for mode: Mode, source: Subcategories) -> Subcategories {
        switch mode {
        case .copy:
            return source
        case .scratch:
            return Subcategories()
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

enum RecurringEngine {
    struct Item: Decodable {
        let ruleID: String
        let category: BudgetCategory
        var subcategory: String
        let amount: Decimal
        let note: String
        let dayOfMonth: Int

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

    struct Backfill {
        let subcategories: Subcategories
        let items: [Item]
        let created: Bool
    }

    struct DuplicateSelection: LocalizedError {
        var errorDescription: String? { "Select each recurring rule only once." }
    }

    static func backfill(subcategories: Subcategories, items: [Item], makeID: () -> String = { UUID().uuidString }) -> Backfill {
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

    static func pendingRuleIDs(_ selected: [String], applied: Set<String>) throws -> [String] {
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

    static func watermarkAfterSuccess(month: String, today: String, previous: Int) -> Int {
        guard MonthMath.contains(date: today, in: month), let day = Int(today.suffix(2)) else { return previous }
        return max(previous, day)
    }
}

enum TransactionValidation {
    struct Fields: Decodable {
        let date: String?
        let amount: Decimal?
        let category: BudgetCategory?
        let subcategory: String?
        let note: String?

        enum CodingKeys: String, CodingKey { case date, amount, category, subcategory, note }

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

    static func decodeParsed(_ fields: Fields) -> Parsed? {
        guard let amount = fields.amount, amount.isFinite,
              let category = fields.category, let note = fields.note,
              let name = fields.subcategory?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return Parsed(amount: abs(amount), category: category, subcategory: name, note: note)
    }
}

enum WriteDisposition {
    case rejected, uncertain

    static func classify(code: String?, status: Int) -> Self {
        guard (400..<600).contains(status), let bytes = code?.utf8, bytes.count == 5,
              bytes.contains(where: { (48...57).contains($0) }),
              bytes.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) }) else { return .uncertain }
        return .rejected
    }

    var retryable: Bool { self == .rejected }
    var uncertain: Bool { self == .uncertain }
}
