import SwiftUI

enum MonthTab: String, CaseIterable {
    case overview = "Overview"
    case activity = "Activity"
    case budget = "Budget"

    var symbol: String {
        switch self {
        case .overview: "house"
        case .activity: "list.bullet"
        case .budget: "chart.pie"
        }
    }
}

/// Items in the native tab bar. `add` never becomes the selection: choosing it opens the entry sheet.
enum MonthBarItem: Hashable {
    case tab(MonthTab)
    case add
}

extension TabRole {
    /// iOS 27 names the separated trailing action; iOS 26 only offers that position to search.
    static var separatedAction: TabRole {
        if #available(iOS 27, *) { .prominent } else { .search }
    }
}
