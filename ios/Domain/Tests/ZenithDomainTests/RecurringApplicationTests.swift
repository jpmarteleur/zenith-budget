import Foundation
import Testing
import ZenithDomain

struct RecurringApplicationTests {
    private let rule = RecurringEngine.Item(
        ruleID: "7c981516-d687-4f87-bc21-5011c9cc1316", category: .bills,
        subcategory: "Phone", amount: 20, note: "Subscription", dayOfMonth: 31
    )

    @Test(arguments: [("2026-02", "2026-02-28"), ("2028-02", "2028-02-29")])
    func overriddenTransactionClampsItsLocalDate(month: String, lastDay: String) {
        let override = Decimal(string: "21.0125")!
        let approved = rule.withAmount(override)
        let details = approved.transaction(in: month)
        #expect(details.date == lastDay)
        #expect(details.amount == override)
        #expect(rule.amount == 20)
        #expect(RecurringEngine.dueItems([rule], month: month, today: lastDay, watermark: 0, applied: []).map(\.id) == [rule.id])
        #expect(RecurringEngine.dueItems([rule], month: month, today: lastDay, watermark: 0, applied: [rule.id]).isEmpty)
    }

    @Test func concurrentInsertUsesConfirmedExistingTransaction() async throws {
        var insertAttempts = 0
        var lookups = 0
        let stored = rule.transaction(in: "2026-02")
        let result: TransactionDetails = try await RecurringEngine.insertOnce(insert: {
            insertAttempts += 1
            throw RecurringEngine.UniqueConflict()
        }, findExisting: {
            lookups += 1
            return stored
        })
        #expect(result == stored)
        #expect(insertAttempts == 1)
        #expect(lookups == 1)
        #expect(try RecurringEngine.pendingRuleIDs([rule.id], applied: [rule.id]).isEmpty)
    }

    @Test func unrelatedUniqueConflictStillFails() async {
        await #expect(throws: RecurringEngine.UniqueConflict.self) {
            let _: TransactionDetails = try await RecurringEngine.insertOnce(insert: {
                throw RecurringEngine.UniqueConflict()
            }, findExisting: { nil })
        }
    }

    @Test func lostResponseDoesNotRetryTheInsert() async {
        struct LostResponse: Error {}
        var insertAttempts = 0
        var gate = ActivityWriteGate()
        let began = gate.begin()
        #expect(began)
        do {
            let _: TransactionDetails = try await RecurringEngine.insertOnce(insert: {
                insertAttempts += 1
                throw LostResponse()
            }, findExisting: {
                Issue.record("An unknown write outcome must be verified by reloading activity.")
                return nil
            })
            Issue.record("A lost response must be surfaced to the caller.")
        } catch {
            gate.finish(requiresReload: true)
        }
        #expect(insertAttempts == 1)
        let beganBeforeReload = gate.begin()
        #expect(!beganBeforeReload)
        gate.didReload()
        let beganAfterReload = gate.begin()
        #expect(beganAfterReload)
    }
}
