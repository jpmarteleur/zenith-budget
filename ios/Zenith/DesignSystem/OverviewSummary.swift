import Charts
import SwiftUI
import ZenithDomain

struct OverviewSummary: View {
    let totals: BudgetTotals
    let month: String
    let balances: [Decimal]
    @State private var selection: Int?
    @Environment(\.dynamicTypeSize) private var typeSize

    private func date(_ index: Int) -> String {
        shortBudgetDate(MonthMath.monthDayToDate(month, day: Double(index + 1)))
    }

    var body: some View {
        let selected = selection.flatMap { balances.indices.contains($0) ? $0 : nil }
        VStack(alignment: .leading, spacing: ZenithStyle.gap) {
            HStack(alignment: .top) {
                BalanceDisplay(label: selected.map { "Net through \(date($0))" } ?? "Remaining to spend",
                               amount: selected.map { balances[$0] } ?? totals.remainingToSpend)
                Spacer(minLength: 0)
                if selected != nil {
                    Button("Latest") { selection = nil }
                        .buttonStyle(.borderless).frame(minHeight: 44)
                }
            }
            if balances.count > 1 {
                plot(active: selected ?? balances.count - 1)
            }
            Divider()
            let income = totals.categories.first { $0.category == .income }?.actual ?? 0
            let outflows = totals.categories.filter { $0.category != .income }.reduce(Decimal.zero) { $0 + $1.actual }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 20))
            layout {
                metric("Income", "arrow.down.left", .income, income)
                if !typeSize.isAccessibilitySize { Divider() }
                metric("Outflows", "arrow.up.right", .expenses, outflows)
            }
            .fixedSize(horizontal: false, vertical: true)
            Divider()
        }
        .padding(.top, ZenithStyle.gap)
        .onChange(of: balances) { selection = nil }
    }

    private func metric(_ label: String, _ symbol: String, _ category: BudgetCategory, _ amount: Decimal) -> some View {
        VStack(alignment: .leading, spacing: ZenithStyle.compact) {
            HStack(spacing: ZenithStyle.compact) {
                Image(systemName: symbol).foregroundStyle(category.tint).accessibilityHidden(true)
                Text(label).foregroundStyle(ZenithStyle.secondary)
            }.font(.subheadline)
            Text(formatMoney(amount)).font(.body.weight(.medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func plot(active: Int) -> some View {
        let values = balances.map { NSDecimalNumber(decimal: $0).doubleValue }
        let last = values.count - 1
        let low = min(0, values.min() ?? 0)
        let high = max(0, values.max() ?? 0)
        let tint = ZenithStyle.accent
        return VStack(spacing: ZenithStyle.compact) {
            Chart {
                RuleMark(y: .value("Zero", 0))
                    .foregroundStyle(.secondary.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 5]))
                ForEach(values.indices, id: \.self) { i in
                    AreaMark(x: .value("Day", i), yStart: .value("Base", low), yEnd: .value("Net", values[i]))
                        .foregroundStyle(LinearGradient(colors: [tint.opacity(0.18), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Day", i), y: .value("Net", values[i]))
                        .foregroundStyle(tint)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                }
                PointMark(x: .value("Day", active), y: .value("Net", values[active]))
                    .foregroundStyle(tint).symbolSize(55)
            }
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .chartXScale(domain: 0...last, range: .plotDimension(padding: 5))
            .chartYScale(domain: low...(high == low ? 1 : high), range: .plotDimension(padding: 8))
            .chartGesture { proxy in
                SpatialTapGesture().onEnded { event in
                    if let day: Double = proxy.value(atX: event.location.x) {
                        selection = min(last, max(0, Int(day.rounded())))
                    }
                }
            }
            .frame(height: 122)
            HStack {
                Text(date(0))
                Spacer()
                if last > 3 && !typeSize.isAccessibilitySize {
                    Text(date(last / 2))
                    Spacer()
                }
                Text(date(last))
            }.font(.caption).foregroundStyle(ZenithStyle.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Daily balance")
        .accessibilityValue("\(date(active)), \(formatMoney(balances[active]))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: selection = min(last, active + 1)
            case .decrement: selection = max(0, active - 1)
            @unknown default: break
            }
        }
    }
}

struct RecurringSummary: View {
    let rules: [RecurringEngine.Item]
    let applied: Set<String>
    let month: String
    let today: String

    var body: some View {
        let pending = rules.filter { !applied.contains($0.ruleID) }.sorted { $0.dayOfMonth < $1.dayOfMonth }
        let due = pending.filter { $0.date(in: month) <= today }
        let next = pending.first
        let status = due.isEmpty ? next.map { "Next on " + shortBudgetDate($0.date(in: month)) } ?? "All recorded"
                                 : "\(due.count) due for review"
        let amount = due.isEmpty ? next?.amount : due.reduce(Decimal.zero) { $0 + $1.amount }
        HStack(spacing: ZenithStyle.gap) {
            Image(systemName: "repeat").font(.title3).foregroundStyle(BudgetCategory.savings.tint)
                .frame(width: 40, height: 40)
                .background(BudgetCategory.savings.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                if let amount {
                    AmountRow(label: "Recurring", amount: amount, prominentLabel: true)
                } else {
                    Text("Recurring").fontWeight(.medium)
                }
                Text(status).font(.footnote).foregroundStyle(ZenithStyle.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(ZenithStyle.secondary)
                .accessibilityHidden(true)
        }
        .padding(14)
        .background(ZenithStyle.surface, in: RoundedRectangle(cornerRadius: ZenithStyle.recurringRadius))
        .accessibilityValue([status, amount.map(formatMoney)].compactMap { $0 }.joined(separator: ", "))
    }
}
