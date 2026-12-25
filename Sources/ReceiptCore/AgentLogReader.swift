import Foundation

/// A new reader belongs to a single selection of agents. Disconnecting
/// drops its file cache. Only today's usage events are cached, in memory.
package actor AgentLogReader {
    private struct File {
        let url: URL
        let modified: Date
        let size: Int
        let version: Int
        let identifier: (any NSCopying & NSObjectProtocol & NSSecureCoding)?
    }

    private struct Parsed {
        var file: File
        var decoder = AgentEventDecoder()
        var resumable = false
        var events = [AgentEvent]()
        var partial = false
    }

    private var cache = [URL: Parsed]()
    private var day: Date?
    private let folders: [LocalAgent: URL]

    package init(folders: [LocalAgent: URL]) { self.folders = folders }

    package func read(now: Date = Date(), calendar: Calendar = .current) throws -> AgentActivity {
        let start = calendar.startOfDay(for: now)
        let weekStart = calendar.date(byAdding: .day, value: -6, to: start) ?? start
        let historyStart = calendar.date(byAdding: .day, value: -13, to: start) ?? start
        if day != start {
            cache.removeAll()
            day = start
        }
        var report = AgentActivity(readAt: now)
        var dayIndexByKey = [String: Int]()
        for offset in 0..<14 {
            let date = calendar.date(byAdding: .day, value: offset, to: historyStart) ?? historyStart
            let key = dateText(date, "yyyy-MM-dd", calendar.timeZone)
            dayIndexByKey[key] = offset
            report.history.days14.append(.init(date: key, tokens: 0))
        }
        var keep = Set<URL>()
        for (agent, folder) in folders {
            try Task.checkCancellation()
            var exists: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &exists), exists.boolValue
            else {
                report.issues[agent] = .missingDirectory
                continue
            }
            let files = try candidates(in: folder, for: agent, since: historyStart, report: &report)
            var seen = Set<AgentEvent.ID>()
            let previous = report.tokens
            for file in files {
                try Task.checkCancellation()
                do {
                    let parsed: Parsed
                    if let saved = cache[file.url], saved.file.identifier?.isEqual(file.identifier) == true,
                        saved.file.modified == file.modified,
                        saved.file.size == file.size
                    {
                        parsed = saved
                    } else {
                        parsed = try parse(file, agent: agent, since: historyStart)
                        cache[file.url] = parsed
                    }
                    keep.insert(file.url)
                    if parsed.partial { report.issues[agent] = .partial }
                    for event in parsed.events where event.time <= now && event.time >= historyStart {
                        switch event.kind {
                        case .usage(let route, let tokens, let input, let cached, let output, let reasoning):
                            // Provider switch tools can copy an entire Codex rollout,
                            // changing its session ID and provider but preserving events.
                            if let id = event.id, !seen.insert(id).inserted { continue }
                            let hour = calendar.component(.hour, from: event.time)
                            if event.time >= start {
                                report.add(tokens, to: route, hour: hour)
                            }
                            let dayKey = dateText(event.time, "yyyy-MM-dd", calendar.timeZone)
                            let dayIndex = dayIndexByKey[dayKey] ?? -1
                            report.addHistory(
                                tokens, to: route, dayIndex: dayIndex, hour: hour,
                                inWeek: event.time >= weekStart,
                                input: input, cached: cached, output: output, reasoning: reasoning)
                        case .taskCompleted:
                            report.history.tasksCompleted += 1
                        case .toolCall:
                            report.history.toolCalls += 1
                        case .compaction:
                            report.history.compactions += 1
                        }
                    }
                } catch LogInput.Failure.zstd {
                    report.issues[agent] = .needsZstd
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    report.issues[agent] = .partial
                }
            }
            if report.tokens == previous, report.issues[agent] == nil { report.issues[agent] = .noUsage }
        }
        cache = cache.filter { keep.contains($0.key) }
        return report
    }

    private func candidates(
        in root: URL, for agent: LocalAgent, since start: Date, report: inout AgentActivity
    ) throws -> [File] {
        let keys: Set<URLResourceKey> = [
            .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey,
            .fileResourceIdentifierKey,
        ]
        var incomplete = false
        guard
            let listing = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in
                    incomplete = true
                    return true
                })
        else {
            report.issues[agent] = .partial
            return []
        }

        var selected = [URL: File]()
        for case let url as URL in listing {
            try Task.checkCancellation()
            let plain = LogInput.compressed(url) ? url.deletingPathExtension() : url
            guard plain.pathExtension == "jsonl" else { continue }
            let stem = plain.deletingPathExtension().lastPathComponent
            // dsh keeps older generations during migration. A plain log and
            // its compressed copy also represent a single session.
            let key: URL
            let version: Int
            switch agent {
            case .codex:
                guard stem.hasPrefix("rollout-") else { continue }
                key = plain
                version = 0
            case .dsh:
                guard stem == "session" || stem.hasPrefix("session.v"),
                    let generation = stem == "session" ? 0 : Int(stem.dropFirst("session.v".count))
                else { continue }
                key = plain.deletingLastPathComponent()
                version = generation
            }
            guard let info = try? url.resourceValues(forKeys: keys), let date = info.contentModificationDate,
                let size = info.fileSize, info.isRegularFile == true, info.isSymbolicLink != true,
                date >= start
            else { continue }
            if let saved = selected[key],
                saved.version > version
                    || (saved.version == version && saved.modified >= date)
            {
                continue
            }
            selected[key] = File(
                url: url, modified: date, size: size, version: version,
                identifier: info.fileResourceIdentifier)
        }
        if incomplete { report.issues[agent] = .partial }
        // Older originals take precedence over later provider migrations.
        return selected.values.sorted {
            $0.modified != $1.modified ? $0.modified < $1.modified : $0.url.path < $1.url.path
        }
    }

    private func parse(_ file: File, agent: LocalAgent, since start: Date) throws -> Parsed {
        // A long-running Codex session may be hundreds of MB. Resume only
        // append-only, newline-terminated logs on the same file identity.
        var parsed = Parsed(file: file)
        var offset = 0
        if let old = cache[file.url], old.resumable, old.file.size < file.size,
            old.file.identifier?.isEqual(file.identifier) == true
        {
            offset = old.file.size
            parsed = old
            parsed.file = file
        }
        parsed.resumable = try LogInput.read(file.url, offset: offset, size: file.size) { line in
            guard let line else {
                parsed.partial = true
                return
            }
            if let event = parsed.decoder.decode(line, from: agent), event.time >= start {
                parsed.events.append(event)
            }
        }
        parsed.partial = parsed.partial || parsed.decoder.incomplete
        return parsed
    }
}
