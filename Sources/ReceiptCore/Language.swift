@_exported import Localizations

extension Item {
    package var title: String {
        switch self {
        case .tools: return L10n.text(chineseTitle, "Tool breakdown")
        case .day: return L10n.text(chineseTitle, "Today's total")
        case .month: return L10n.text(chineseTitle, "Month to date")
        case .extra: return L10n.text(chineseTitle, "Add-on usage")
        case .balance: return L10n.text(chineseTitle, "Balance and resets")
        case .activity: return L10n.text(chineseTitle, "Tokens and completed sessions")
        case .progress: return L10n.text(chineseTitle, "Time vs. usage")
        case .hours: return L10n.text(chineseTitle, "Today by hour")
        case .days: return L10n.text(chineseTitle, "This month by day")
        case .months: return L10n.text(chineseTitle, "Last six months")
        case .footer: return L10n.text(chineseTitle, "Stamp and footer")
        }
    }
}
