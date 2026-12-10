import SwiftUI
import ZenithDomain

struct AllocationEditor: View {
    let category: BudgetCategory
    let item: Subcategory
    let balance: Decimal
    let isWriting: Bool
    let isReloading: Bool
    let requiresReload: Bool
    let message: String?
    let save: (Decimal, Bool) async -> Void
    let reload: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var amount: String
    @State private var included: Bool
    @State private var validation: String?

    init(
        category: BudgetCategory, item: Subcategory, balance: Decimal,
        isWriting: Bool, isReloading: Bool, requiresReload: Bool, message: String?,
        save: @escaping (Decimal, Bool) async -> Void, reload: @escaping () async -> Void
    ) {
        self.category = category
        self.item = item
        self.balance = balance
        self.isWriting = isWriting
        self.isReloading = isReloading
        self.requiresReload = requiresReload
        self.message = message
        self.save = save
        self.reload = reload
        _amount = State(initialValue: NSDecimalNumber(decimal: item.expected).stringValue)
        _included = State(initialValue: item.excludeFromBudget != true)
    }

    private var expected: Decimal? { TransactionValidation.parseAmount(amount, locale: locale) }
    private var isBusy: Bool { isWriting || isReloading }

    var body: some View {
        NavigationStack {
            Form {
                if let error = validation ?? message {
                    Section {
                        Label(error, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.secondary)
                            .accessibilityAddTraits(.updatesFrequently)
                        if requiresReload {
                            Button("Reload activity") { Task { await reload() } }
                                .disabled(isReloading)
                        }
                    }
                }
                Section(category.rawValue) {
                    LabeledContent("Planned amount (USD)") {
                        TextField("Planned amount (USD)", text: $amount)
                            .keyboardType(.numbersAndPunctuation)
                            .autocorrectionDisabled()
                            .multilineTextAlignment(.trailing)
                    }
                    Toggle("Include in budget totals", isOn: $included)
                }
                .disabled(isBusy || requiresReload)
                if let expected {
                    let remaining = BudgetCalculator.planningBalance(
                        afterEditing: balance, category: category, current: item, expected: expected, excluded: !included
                    )
                    Section("After saving") {
                        AmountRow(
                            label: "Remaining to allocate",
                            amount: BudgetCalculator.planStatus(remaining) == .allocated ? 0 : remaining,
                            highlightNegative: true
                        )
                    }
                }
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(requiresReload ? "Close" : "Cancel") { dismiss() }
                        .disabled(isBusy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isBusy {
                        ProgressView().accessibilityLabel(isWriting ? "Saving allocation" : "Reloading activity")
                    } else if !requiresReload {
                        Button("Save") { submit() }
                    }
                }
            }
        }
        .interactiveDismissDisabled(isBusy)
    }

    private func submit() {
        guard !isBusy, !requiresReload else { return }
        guard let expected else {
            validation = "Enter a valid planned amount."
            return
        }
        validation = nil
        let excluded = !included
        Task { await save(expected, excluded) }
    }
}
