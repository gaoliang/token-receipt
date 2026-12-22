import AppKit
import ReceiptCore

extension PlanID {
    var brand: Brand {
        switch self {
        case .codex: return .openai
        case .antigravity: return .antigravity
        case .vercel: return .vercel
        }
    }
}

extension ModelGroup {
    var brands: [Brand] {
        switch name.lowercased() {
        case "gemini models": return [.gemini]
        case "claude and gpt models": return [.claude, .openai]
        default: return []
        }
    }
}

extension LocalAgent {
    var brand: Brand { self == .codex ? .codex : .deepseek }
}

extension Brand {
    /// Use the model family or an explicit provider namespace. Unknown IDs keep their text
    /// without guessing a brand from the gateway routing the request.
    static func model(_ identifier: String?) -> Brand? {
        guard let identifier else { return nil }
        let name = identifier.lowercased().split(separator: "/").last ?? ""
        let family = name.prefix { $0.isLetter }
        switch family {
        case "gpt", "chatgpt", "codex": return .openai
        case "deepseek": return .deepseek
        case "claude": return .claude
        case "gemini": return .gemini
        case "kimi": return .kimi
        case "grok": return .grok
        case "qwen": return .qwen
        case "glm": return .zai
        default:
            switch identifier.lowercased().split(separator: "/").first {
            case "openai": return .openai
            case "deepseek": return .deepseek
            case "anthropic": return .claude
            default: return nil
            }
        }
    }

    static func provider(_ name: String) -> Brand? {
        switch name {
        case "Vercel AI Gateway": return .vercel
        case "OpenAI": return .openai
        case "DeepSeek": return .deepseek
        default: return nil
        }
    }

    /// Decode only bundled vector paths, once. Both print and settings can
    /// still display the full service name if the system decoder is unavailable.
    private static let glyphs: [Brand: CGImage] = {
        var result = [Brand: CGImage]()
        for mark in allCases {
            let svg = """
                <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="96" height="96" fill="#151513" fill-rule="evenodd">\(mark.paths)</svg>
                """
            if let image = NSImage(data: Data(svg.utf8)) {
                result[mark] = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
        }
        return result
    }()

    var glyph: CGImage? { Self.glyphs[self] }
}

extension Pen {
    /// Draw on the ink layer before the regular paper grain and dropout pass.
    /// Return the next text position so a missing mark leaves no gap.
    func brand(_ mark: Brand?, x: Double = 24, y: Double, size: Double) -> Double {
        guard let glyph = mark?.glyph else { return x }
        group {
            c.setAlpha(0.88)
            c.interpolationQuality = .high
            image(glyph, boxRect(x, y - size / 2, size, size))
        }
        return x + size + 5
    }
}
