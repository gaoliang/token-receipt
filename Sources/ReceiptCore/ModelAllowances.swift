import Foundation

/// A group keeps its provider name for matching. Only compact labels use aliases.
package struct ModelGroup: Hashable, Sendable {
    package let name: String

    package var shortName: String {
        switch name.lowercased() {
        case "gemini models": return "Gemini"
        case "claude and gpt models": return "Claude / GPT"
        default: return name
        }
    }
}

extension WindowDescriptor {
    package var modelGroup: ModelGroup? {
        guard case .interval(_, let name?) = self else { return nil }
        return ModelGroup(name: name)
    }

    package var periodTitle: String {
        guard case .interval(let minutes, _) = self else { return title }
        return WindowDescriptor.interval(minutes: minutes, group: nil).title
    }

    package var compactTitle: String {
        guard let group = modelGroup else { return title }
        return group.shortName + " · " + periodTitle
    }
}

extension UsageWindow {
    package var modelGroup: ModelGroup? { descriptor?.modelGroup }
    package var periodTitle: String { descriptor?.periodTitle ?? title }
}

extension UsageSnapshot {
    /// Keep the model order reported by agy even when one group runs out.
    package var modelAllowances: [(group: ModelGroup, windows: [UsageWindow])] {
        guard scope.providerID == PlanID.antigravity.rawValue else { return [] }
        var groups = [(group: ModelGroup, windows: [UsageWindow])]()
        for window in windows {
            guard let group = window.modelGroup else { return [] }
            if let index = groups.firstIndex(where: { $0.group == group }) {
                groups[index].windows.append(window)
            } else {
                groups.append((group, [window]))
            }
        }
        return groups
    }

    /// A manual reading may contain short and weekly windows. Expiring one must
    /// not discard a still-current reading or silently issue another CLI request.
    package func currentReading(for key: Scope, at now: Date) -> UsageSnapshot? {
        var current = self
        if origin == .live, scope.providerID == PlanID.antigravity.rawValue {
            current.windows.removeAll { !$0.valid(now) }
            guard !current.windows.isEmpty else { return nil }
        }
        return current.valid(key, now) ? current : nil
    }
}
