import SwiftUI
import ZenithDomain

enum ZenithStyle {
    static let canvas = color(0x0B0D0E)
    static let surface = color(0x191C1D)
    static let ink = color(0xF7FAF9)
    static let secondary = color(0xA5ABAE)
    static let accent = color(0x75E8BB)
    static let negativeBalance = color(0xFF997F)

    static let sectionTitle = Font.title3.weight(.semibold)
    static let caption = Font.subheadline
    static let compact: CGFloat = 4
    static let gap: CGFloat = 12
    static let inset: CGFloat = 16
    static let pageInset: CGFloat = 20
    static let recurringRadius: CGFloat = 18
    static let tileRadius: CGFloat = 21

    static func rowInsets(top: CGFloat, bottom: CGFloat) -> EdgeInsets {
        EdgeInsets(top: top, leading: pageInset, bottom: bottom, trailing: pageInset)
    }

    fileprivate static func color(_ rgb: UInt32) -> Color {
        Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

extension BudgetCategory {
    var tint: Color {
        switch self {
        case .income: ZenithStyle.color(0x78E0AC)
        case .expenses: ZenithStyle.color(0xFF997F)
        case .bills: ZenithStyle.color(0xFFC66E)
        case .savings: ZenithStyle.color(0x78D8F4)
        case .investments: ZenithStyle.color(0xB7A2FF)
        case .debts: ZenithStyle.color(0xF891BC)
        }
    }

    var symbol: String {
        switch self {
        case .income: "arrow.down.left"
        case .expenses: "bag"
        case .bills: "doc.text"
        case .savings: "banknote"
        case .investments: "chart.line.uptrend.xyaxis"
        case .debts: "creditcard"
        }
    }
}
