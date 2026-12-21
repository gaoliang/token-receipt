import Foundation

/// Store language IDs separately from user-facing labels and billing settings.
package enum Language: String, CaseIterable, Sendable {
    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"

    package var title: String {
        switch self {
        case .system: return L10n.text("跟随系统", "System")
        case .simplifiedChinese: return "简体中文"
        case .english: return "English"
        }
    }

    package static func preferred(_ identifiers: [String]) -> Self {
        for id in identifiers {
            switch id.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased() {
            case "zh": return .simplifiedChinese
            case "en": return .english
            default: continue
            }
        }
        return .english
    }
}

package enum L10n {
    private static let systemLanguage = Language.preferred(Locale.preferredLanguages)
    private static let state = State()

    // The app switches languages on the main actor. Provider and installation
    // errors can be rendered from background tasks.
    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var selection = Language.simplifiedChinese
    }

    package static var language: Language {
        get { state.lock.withLock { state.selection } }
        set { state.lock.withLock { state.selection = newValue } }
    }

    package static var isEnglish: Bool {
        let selected = language
        return (selected == .system ? systemLanguage : selected) == .english
    }

    package static func text(_ chinese: @autoclosure () -> String, _ english: @autoclosure () -> String)
        -> String
    {
        isEnglish ? english() : chinese()
    }
}
