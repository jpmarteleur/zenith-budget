import SwiftUI
import ZenithDomain

struct ActivityCalendar: View {
    let month: String
    let day: String
    let rows: [TransactionRow]
    let pending: [RecurringEngine.Item]
    let select: (String) -> Void

    var body: some View {
        let calendar = Calendar(identifier: .gregorian)
        let parts = month.split(separator: "-").compactMap { Int($0) }
        if parts.count == 2,
            let start = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 1)),
            let days = calendar.range(of: .day, in: .month, for: start)
        {
            let offset = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
            let income = Set(rows.filter { $0.category == .income }.map(\.date))
            let outflows = Set(rows.filter { $0.category != .income }.map(\.date))
            let scheduled = Set(pending.map { $0.date(in: month) })
            VStack(spacing: 2) {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { i in
                        Text(Calendar.current.veryShortWeekdaySymbols[(i + calendar.firstWeekday - 1) % 7])
                            .font(.caption).foregroundStyle(ZenithStyle.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                ForEach(0..<((days.count + offset + 6) / 7), id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { column in
                            let number = week * 7 + column - offset + 1
                            if days.contains(number) {
                                let key = MonthMath.monthDayToDate(month, day: Double(number))
                                let marks = [income.contains(key), outflows.contains(key), scheduled.contains(key)]
                                Button {
                                    select(key)
                                } label: {
                                    VStack(spacing: 4) {
                                        Text(String(number)).font(.body.weight(.medium))
                                        HStack(spacing: 3) {
                                            ForEach(0..<3, id: \.self) { i in
                                                if marks[i] { dot(i) }
                                            }
                                        }.frame(height: 5)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(
                                        day == key ? ZenithStyle.accent.opacity(0.18) : .clear,
                                        in: RoundedRectangle(cornerRadius: 12)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12).stroke(
                                            day == key ? ZenithStyle.accent : .clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(shortBudgetDate(key))
                                .accessibilityValue(
                                    labels.indices.filter { marks[$0] }.map { labels[$0] }.joined(separator: ", ")
                                )
                                .accessibilityAddTraits(day == key ? .isSelected : [])
                            } else {
                                Color.clear.frame(maxWidth: .infinity).frame(height: 44)
                            }
                        }
                    }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            HStack {
                ForEach(labels.indices, id: \.self) { i in
                    dot(i)
                    Text(labels[i]).font(.caption).foregroundStyle(ZenithStyle.secondary)
                }
            }
            .padding(.vertical, 8)
        }
    }

    private let labels = ["Income", "Outflow", "Scheduled"]

    private func dot(_ i: Int) -> some View {
        Circle().fill(
            [BudgetCategory.income.tint, BudgetCategory.expenses.tint, BudgetCategory.bills.tint][i]
        )
        .frame(width: 5, height: 5)
    }
}
