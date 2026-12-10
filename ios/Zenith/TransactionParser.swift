import Foundation
import ZenithDomain

enum TransactionParser {
    private static let endpoint = URL(string: "https://zenith-budget.vercel.app/api/parse-transaction")!

    enum Failure: LocalizedError {
        case signInRequired, unavailable, invalidProposal

        var errorDescription: String? {
            switch self {
            case .signInRequired: "Could not verify your session. Sign in again or enter the transaction manually."
            case .unavailable: "Quick entry is unavailable. Try again or enter the transaction manually."
            case .invalidProposal: "Could not read this transaction. Try rephrasing it or enter it manually."
            }
        }
    }

    private struct RequestBody: Encodable {
        struct SubcategoryName: Encodable {
            let name: String
        }

        let text: String
        let subcategories: [String: [SubcategoryName]]
        let today: String
    }

    static func parse(_ text: String, subcategories: Subcategories, token: String) async throws -> TransactionDetails {
        let today = MonthMath.todayKey()
        let names = Dictionary(uniqueKeysWithValues: BudgetCategory.allCases.map { category in
            (category.rawValue, subcategories[category].map { RequestBody.SubcategoryName(name: $0.name) })
        })
        var request = URLRequest(url: endpoint, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(RequestBody(text: text, subcategories: names, today: today))

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 401 { throw Failure.signInRequired }
        guard status == 200 else { throw Failure.unavailable }
        guard let proposal = TransactionValidation.parsedProposal(from: data, today: today) else {
            throw Failure.invalidProposal
        }
        return proposal
    }
}
