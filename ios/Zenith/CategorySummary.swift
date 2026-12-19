import SwiftUI
import ZenithDomain

struct CategorySummary: View {
    let category: CategoryTotals
    let canEdit: Bool
    var expanded = false
    let edit: (Subcategory) -> Void

    var body: some View {
        if expanded {
            heading
            subcategories
        } else if category.subcategories.isEmpty {
            heading
        } else {
            DisclosureGroup { subcategories } label: { heading }
        }
    }

    private var heading: some View {
        let activity = category.planActivity
        return VStack(alignment: .leading, spacing: ZenithStyle.compact) {
            Label(category.category.rawValue, systemImage: category.category.symbol)
                .font(.headline)
                .foregroundStyle(category.category.tint)
            AmountRow(label: "Planned", amount: category.expected)
            AmountRow(label: category.category.goalVerb?.capitalized ?? "Recorded", amount: category.actual)
            if category.category.goalVerb == nil && (category.expected != 0 || category.actual != 0) {
                AmountRow(label: activity.label == "over" ? "Over plan" : "Left in plan", amount: activity.amount)
            }
            if let percent = activity.percent {
                let percentage = (percent / 100).formatted(.percent.precision(.fractionLength(0)))
                ProgressView(value: NSDecimalNumber(decimal: min(max(percent, 0), 100)).doubleValue, total: 100) {
                    EmptyView()
                } currentValueLabel: {
                    Text(percentage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .tint(category.category.tint)
                .accessibilityLabel("Percentage of plan")
                .accessibilityValue(percentage)
            }
        }
        .padding(.vertical, ZenithStyle.gap)
    }

    private var subcategories: some View {
        ForEach(Array(category.subcategories.enumerated()), id: \.offset) { _, activity in
            if let plan = activity.planned {
                Button {
                    edit(plan)
                } label: {
                    HStack {
                        subcategoryDetails(activity)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edit allocation")
                .disabled(!canEdit)
            } else {
                subcategoryDetails(activity)
            }
        }
    }

    private func subcategoryDetails(_ activity: SubcategoryActivity) -> some View {
        VStack(alignment: .leading, spacing: ZenithStyle.compact) {
            Text(activity.name).font(.subheadline.bold())
            if let plan = activity.planned {
                AmountRow(label: "Planned", amount: plan.expected)
                if plan.excludeFromBudget == true {
                    Text("Excluded from totals").font(.caption).foregroundStyle(.secondary)
                }
            }
            AmountRow(label: "Recorded", amount: activity.actual)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

private extension CategoryTotals {
    var planActivity: BudgetCalculator.Activity {
        BudgetCalculator.activity(category: category, expected: expected, actual: actual)
    }
}

struct CategoryHeader: View {
    let categories: [CategoryTotals]
    @Binding var showList: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let over = categories.filter { $0.planActivity.label == "over" }.count
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                             : AnyLayout(HStackLayout(spacing: ZenithStyle.gap))
        layout {
            Text("Categories").font(ZenithStyle.sectionTitle).accessibilityAddTraits(.isHeader)
            HStack(spacing: ZenithStyle.gap) {
                if !stacked { Spacer(minLength: 0) }
                if over > 0 {
                    Text("\(over) over plan").font(.footnote).foregroundStyle(ZenithStyle.secondary)
                }
                if stacked { Spacer(minLength: 0) }
                Button { showList.toggle() } label: {
                    Text(showList ? "Tiles" : "List").frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.borderless)
            }
        }
        .listRowInsets(ZenithStyle.rowInsets(top: 10, bottom: 0))
        .listRowSeparator(.hidden)
    }
}

struct CategoryTiles: View {
    let categories: [CategoryTotals]
    let open: (BudgetCategory) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let count = typeSize >= .xxLarge ? 1 : 2
        let columns = Array(repeating: GridItem(.flexible(), spacing: ZenithStyle.gap), count: count)
        LazyVGrid(columns: columns, spacing: ZenithStyle.gap) {
            ForEach(categories, id: \.category) { totals in
                Button {
                    open(totals.category)
                } label: {
                    tile(totals)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func tile(_ totals: CategoryTotals) -> some View {
        let category = totals.category
        let activity = totals.planActivity
        let caption = activity.label == "over" ? "\(formatMoney(activity.amount)) over plan"
            : totals.expected == 0 ? "No plan" : "of \(formatMoney(totals.expected))"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: category.symbol).accessibilityHidden(true)
                Text(category.rawValue).minimumScaleFactor(0.82)
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(category.tint)
            Text(formatMoney(totals.actual))
                .font(.title3.weight(.medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65)
            if let percent = activity.percent {
                ProgressView(value: NSDecimalNumber(decimal: min(max(percent, 0), 100)).doubleValue, total: 100)
                    .tint(category.tint)
                    .accessibilityValue((percent / 100).formatted(.percent.precision(.fractionLength(0))))
            }
            Text(caption).font(.footnote).foregroundStyle(ZenithStyle.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .leading)
        .background(category.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: ZenithStyle.tileRadius))
        .accessibilityElement(children: .combine)
        .accessibilityHint("Show category and allocations")
    }
}
