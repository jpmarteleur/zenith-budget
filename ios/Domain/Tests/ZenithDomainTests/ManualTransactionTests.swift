import Foundation
import Testing
@testable import ZenithDomain

struct ManualTransactionTests {
    private let usd = Locale(identifier: "en_US")

    // The web uses a required number field with step="any" and checks finiteness.
    @Test(arguments: ["0", "0.01", "-1.2345", "1e-3"])
    func acceptsSignedAndFractionalAmounts(_ input: String) {
        #expect(TransactionValidation.parseAmount(input, locale: usd) == Decimal(string: input))
    }

    @Test(arguments: [" ", "-", "1abc", "1e", "Infinity", "1,234", "0x10"])
    func rejectsIncompleteOrNonDecimalAmounts(_ input: String) {
        #expect(TransactionValidation.parseAmount(input, locale: usd) == nil)
    }

    @Test func acceptsLocalDecimalSeparator() {
        #expect(TransactionValidation.parseAmount("-0,01", locale: Locale(identifier: "es_UY")) == Decimal(string: "-0.01"))
    }

    @Test func proposalUsesTheClientsDateAndOnlyReadsReviewFields() {
        let payload = Data(#"{"amount":-0.01,"category":"Expenses","subcategory":" Café ","note":"prueba 0.01","date":"2025-01-01","id":"unexpected"}"#.utf8)
        let proposal = TransactionValidation.parsedProposal(from: payload, today: "2024-02-29")
        #expect(proposal == TransactionDetails(date: "2024-02-29", category: .expenses, subcategory: "Café",
                                               amount: Decimal(string: "0.01")!, note: "prueba 0.01"))
    }

    @Test(arguments: ["08007", "40003"])
    func unknownDatabaseOutcomeRequiresReload(_ code: String) {
        #expect(WriteDisposition.classify(code: code, status: 500).uncertain)
    }

    // transactionMonthBounds uses the last real day of the month.
    @Test func datesStayInTheBudgetMonth() {
        #expect(TransactionValidation.inputError(details(date: "2024-02-29"), month: "2024-02") == nil)
        #expect(TransactionValidation.inputError(details(date: "2023-02-29"), month: "2023-02") != nil)
        #expect(TransactionValidation.inputError(details(date: "2024-03-01"), month: "2024-02") != nil)
    }

    // useBudget resolves a new transaction by trimmed, case-insensitive name.
    @Test func addReusesTheStoredSubcategoryNameWithinTheCategory() {
        var plan = Subcategories()
        plan[.expenses] = [Subcategory(id: "1", name: "Café", expected: 100)]
        #expect(TransactionValidation.existingSubcategory(for: details(name: "  CAFÉ  "), in: plan) == "Café")
        #expect(TransactionValidation.existingSubcategory(for: details(category: .bills, name: "Café"), in: plan) == nil)
        #expect(TransactionValidation.existingSubcategory(for: details(name: "Cafe\u{301}"), in: plan) == nil)
    }

    // TransactionEditor preserves the exact original historical name when editing.
    @Test func editRetainsTheOriginalHistoricalNameOrUsesAnExistingName() {
        let original = details(name: "Former café ")
        var plan = Subcategories()
        plan[.expenses] = [Subcategory(id: "1", name: "Café", expected: 100)]
        #expect(TransactionValidation.allowsEdit(original, original: original, in: plan))
        #expect(TransactionValidation.allowsEdit(details(name: "Café"), original: original, in: plan))
        #expect(!TransactionValidation.allowsEdit(details(name: "Former café"), original: original, in: plan))
        #expect(!TransactionValidation.allowsEdit(details(name: "Former cafe\u{301} "), original: original, in: plan))
        #expect(!TransactionValidation.allowsEdit(details(category: .bills, name: original.subcategory), original: original, in: plan))
    }

    // The web blocks a second submit during a write and requires a reload when its outcome is unknown.
    @Test func uncertainOutcomeBlocksWritesUntilActivityReloads() {
        var gate = ActivityWriteGate()
        let first = gate.begin()
        let duplicate = gate.begin()
        #expect(first)
        #expect(!duplicate)
        gate.finish(requiresReload: true)
        let beforeReload = gate.begin()
        #expect(!beforeReload)
        #expect(gate.requiresReload)
        gate.didReload()
        let afterReload = gate.begin()
        #expect(afterReload)
        gate.finish()
        let afterSuccess = gate.begin()
        #expect(afterSuccess)
    }

    private func details(date: String = "2024-02-01", category: BudgetCategory = .expenses, name: String = "Café") -> TransactionDetails {
        TransactionDetails(date: date, category: category, subcategory: name, amount: Decimal(string: "0.01")!, note: "")
    }
}
