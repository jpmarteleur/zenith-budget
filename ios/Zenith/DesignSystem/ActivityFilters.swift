import SwiftUI
import ZenithDomain

struct ActivityFilters: View {
    @Binding var query: String
    @Binding var category: BudgetCategory?

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search transactions", text: $query)
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button("Clear search", systemImage: "xmark.circle.fill") { query = "" }
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(ZenithStyle.surface, in: RoundedRectangle(cornerRadius: 14))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    chip(nil)
                    ForEach(BudgetCategory.allCases, id: \.self) { chip($0) }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func chip(_ value: BudgetCategory?) -> some View {
        let selected = category == value
        return Button { category = value } label: {
            Text(value?.rawValue ?? "All")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .foregroundStyle(selected ? ZenithStyle.canvas : ZenithStyle.ink)
                .background(selected ? ZenithStyle.accent : ZenithStyle.surface, in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
