import SwiftUI
import ZenithDomain

extension BudgetTotals {
    var allocationBalance: Decimal {
        BudgetCalculator.planStatus(remainingToBudget) == .allocated ? 0 : remainingToBudget
    }
}

struct AllocationSummary: View {
    let totals: BudgetTotals

    var body: some View {
        VStack(alignment: .leading, spacing: ZenithStyle.inset) {
            BalanceDisplay(label: "Remaining to allocate", amount: totals.allocationBalance)
            AmountRow(label: "Remaining to spend", amount: totals.remainingToSpend, highlightNegative: true)
        }
        .padding(.top, ZenithStyle.gap)
        .listRowSeparator(.hidden)
    }
}

struct BalanceDisplay: View {
    let label: String
    let amount: Decimal
    @ScaledMetric(relativeTo: .largeTitle) private var size = 45

    var body: some View {
        var value = AttributedString(formatMoney(amount))
        if let start = value.characters.lastIndex(of: ".") {
            value[start...].foregroundColor = amount < 0 ? ZenithStyle.negativeBalance.opacity(0.8) : ZenithStyle.secondary
        }
        return VStack(alignment: .leading, spacing: ZenithStyle.compact) {
            Text(label).font(ZenithStyle.caption).foregroundStyle(ZenithStyle.secondary)
            Text(value)
                .font(.system(size: size, weight: .medium))
                .tracking(-size * 0.035)
                .foregroundStyle(amount < 0 ? ZenithStyle.negativeBalance : ZenithStyle.ink)
                .lineLimit(1).minimumScaleFactor(0.5)
        }
        .accessibilityElement(children: .combine)
    }
}

struct TransactionSummary: View {
    let transaction: TransactionRow

    var body: some View {
        let category = transaction.category
        let note = transaction.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        HStack(alignment: .center, spacing: ZenithStyle.gap) {
            Image(systemName: category.symbol)
                .font(.body)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(category.tint)
                .frame(width: 40, height: 40)
                .background(category.tint.opacity(0.13), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: ZenithStyle.compact) {
                AmountRow(
                    label: note.isEmpty ? transaction.subcategory : note,
                    amount: transaction.amount,
                    prominentLabel: true,
                    display: formatDirectedMoney(transaction.amount, category: category)
                )
                Text([note.isEmpty ? category.rawValue : transaction.subcategory, relativeBudgetDate(transaction.date)]
                    .joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(ZenithStyle.secondary)
            }
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }
}

/// A recurring item not yet recorded this month, shown under its day in the calendar.
struct ScheduledSummary: View {
    let rule: RecurringEngine.Item
    let due: Bool

    var body: some View {
        let note = rule.note.trimmingCharacters(in: .whitespacesAndNewlines)
        HStack(alignment: .center, spacing: ZenithStyle.gap) {
            Image(systemName: "repeat")
                .font(.body)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(BudgetCategory.bills.tint)
                .frame(width: 40, height: 40)
                .background(BudgetCategory.bills.tint.opacity(0.13), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: ZenithStyle.compact) {
                AmountRow(label: note.isEmpty ? rule.subcategory : note, amount: rule.amount, prominentLabel: true,
                          display: formatDirectedMoney(rule.amount, category: rule.category))
                Text(due ? "Due · Review" : "Scheduled")
                    .font(.footnote)
                    .foregroundStyle(ZenithStyle.secondary)
            }
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }
}

struct AmountRow: View {
    let label: String
    let amount: Decimal
    var highlightNegative = false
    var prominentLabel = false
    /// Replaces the formatted amount, for rows that show direction instead of the stored sign.
    var display: String?

    private var title: some View {
        Text(label)
            .foregroundStyle(prominentLabel ? Color.primary : Color.secondary)
            .fontWeight(prominentLabel ? .medium : .regular)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                title.fixedSize()
                Spacer()
                amountText.fixedSize()
            }
            VStack(alignment: .leading, spacing: ZenithStyle.compact) {
                title
                amountText.fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var amountText: some View {
        Text(display ?? formatMoney(amount))
            .fontWeight(.medium)
            .monospacedDigit()
            .foregroundStyle(highlightNegative && amount < 0 ? ZenithStyle.negativeBalance : Color.primary)
    }
}

func formatMoney(_ amount: Decimal) -> String {
    amount.formatted(.currency(code: "USD").locale(Locale(identifier: "en-US")))
}

/// Money leaving the budget shows a minus; income and refunds of outflows show no sign.
/// Display only: stored amounts are unchanged.
func formatDirectedMoney(_ amount: Decimal, category: BudgetCategory) -> String {
    let value = category == .income ? amount : -amount
    let text = formatMoney(value.magnitude)
    return value < 0 ? "−" + text : text
}

/// "Today" or "Yesterday" for recent local days, otherwise the short date.
func relativeBudgetDate(_ key: String) -> String {
    let today = MonthMath.todayKey()
    if key == today { return "Today" }
    if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now),
       key == MonthMath.todayKey(at: yesterday) { return "Yesterday" }
    return shortBudgetDate(key)
}

func shortBudgetDate(_ key: String) -> String {
    // The month picker provides the year. Keep the local day from the stored key.
    let month = String(key.prefix(7))
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = .autoupdatingCurrent
    let names = calendar.shortMonthSymbols
    guard MonthMath.contains(date: key, in: month),
          let number = Int(month.suffix(2)), names.indices.contains(number - 1),
          let day = Int(key.suffix(2)) else { return key }
    return "\(names[number - 1]) \(day)"
}
