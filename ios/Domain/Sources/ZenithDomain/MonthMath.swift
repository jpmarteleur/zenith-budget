import Foundation

public enum MonthMath {
    public static func todayKey(at instant: Date = .now, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: instant)
        return String(format: "%04d-%02d-%02d", parts.year ?? 1, parts.month ?? 1, parts.day ?? 1)
    }

    public static func currentMonthKey(at instant: Date = .now, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        String(todayKey(at: instant, timeZone: timeZone).prefix(7))
    }

    public static func monthDayToDate(_ month: String, day: Double) -> String {
        let maximum = daysInMonth(month)
        let clamped = day.isNaN ? 1 : Int(min(max(day.rounded(.towardZero), 1), Double(maximum)))
        return "\(month)-\(String(format: "%02d", clamped))"
    }

    public static func isDue(on month: String, day: Double, today: String) -> Bool {
        monthDayToDate(month, day: day) <= today
    }

    public static func resolveSourceMonth(available: [String], target: String, source: String?) -> String? {
        if let source, available.contains(source) { return source }
        if let (year, month) = monthComponents(target) {
            let previous = month == 1 ? String(format: "%04d-12", year - 1) : String(format: "%04d-%02d", year, month - 1)
            if available.contains(previous) { return previous }
        }
        return available.max()
    }

    public static func nextMonth(after key: String) -> String {
        guard let (year, month) = monthComponents(key), key != "9999-12" else { return key }
        return month == 12 ? String(format: "%04d-01", year + 1) : String(format: "%04d-%02d", year, month + 1)
    }

    public static func contains(date: String, in month: String) -> Bool {
        guard monthComponents(month) != nil, date.utf8.count == 10, date.hasPrefix("\(month)-") else { return false }
        let day = date.utf8.suffix(2)
        return day.allSatisfy { (48...57).contains($0) }
            && date >= monthDayToDate(month, day: 1) && date <= monthDayToDate(month, day: 31)
    }

    private static func monthComponents(_ month: String) -> (Int, Int)? {
        let parts = month.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].utf8.count == 4, parts[1].utf8.count == 2,
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              let year = Int(parts[0]), let number = Int(parts[1]), (1...12).contains(number) else { return nil }
        return (year, number)
    }

    private static func daysInMonth(_ month: String) -> Int {
        guard let (year, number) = monthComponents(month), year > 0 else { return 31 }
        switch number {
        case 2: return year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400)) ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }
}
