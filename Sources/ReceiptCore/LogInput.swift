import Foundation

/// Stream a JSONL log with bounded line and file buffers, including dsh's
/// concatenated Zstandard frames. nil denotes an intentionally skipped row.
enum LogInput {
    enum Failure: Error { case limit, zstd, corrupt }

    static func compressed(_ url: URL) -> Bool { ["zst", "zstd"].contains(url.pathExtension) }

    // Return whether the reader ended on a record boundary. Never retain a
    // partial transcript line to resume a growing log.
    static func read(_ url: URL, offset: Int, size: Int, receive: (Data?) -> Void) throws -> Bool {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        if !compressed(url) {
            try file.seek(toOffset: UInt64(offset))
            return try lines(file, size: size - offset, receive: receive)
        }

        let decoder = try decompressor()
        let pipe = Pipe()
        decoder.standardInput = file
        decoder.standardOutput = pipe
        decoder.standardError = FileHandle.nullDevice
        decoder.environment = [:]
        decoder.currentDirectoryURL = URL(fileURLWithPath: "/")
        try decoder.run()
        defer {
            try? pipe.fileHandleForReading.close()
            if decoder.isRunning { decoder.terminate() }
        }
        _ = try lines(pipe.fileHandleForReading, size: nil, receive: receive)
        decoder.waitUntilExit()
        if decoder.terminationStatus == 2 { throw Failure.zstd }
        guard decoder.terminationStatus == 0 else { throw Failure.corrupt }
        return false
    }

    // macOS 13 has no public Zstandard decoder. Prefer zstd, falling back
    // to Node's built-in codec. No shell, package downloads or network calls.
    private static func decompressor() throws -> Process {
        let process = Process()
        let bin = ["/opt/homebrew/bin/", "/usr/local/bin/"]
        let installed = FileManager.default.isExecutableFile(atPath:)
        if let zstd = bin.map({ $0 + "zstd" }).first(where: installed) {
            process.executableURL = URL(fileURLWithPath: zstd)
            process.arguments = ["-dcq"]
            return process
        }
        let nodes =
            [
                "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/primary-runtime/dependencies/node/bin/node",
                "/Applications/Codex.app/Contents/Resources/node",
                "/Applications/ChatGPT.app/Contents/Resources/node",
            ] + bin.map { $0 + "node" }
        guard let node = nodes.first(where: installed) else { throw Failure.zstd }
        process.executableURL = URL(fileURLWithPath: node)
        process.arguments = [
            "-e",
            """
            const { createZstdDecompress } = require("node:zlib");
            if (!createZstdDecompress) process.exit(2);
            require("node:stream").pipeline(process.stdin, createZstdDecompress(), process.stdout,
              error => { if (error) process.exitCode = 1; });
            """,
        ]
        return process
    }

    private static func lines(_ handle: FileHandle, size: Int?, receive: (Data?) -> Void) throws -> Bool {
        // Plaintext is limited to the size observed at enumeration. Bound
        // decompression separately because a frame can expand arbitrarily.
        var remaining = size ?? 512 * 1024 * 1024
        let maxLine = 8 * 1024 * 1024
        let newline = Data([10])
        var row = Data()
        var skipping = false
        while remaining > 0 {
            try Task.checkCancellation()
            // FileHandle and Foundation's byte searches may autorelease
            // buffers. Drain them per chunk, even during a long first scan.
            let bytes = try autoreleasepool { () throws -> Int in
                guard let buffer = try handle.read(upToCount: min(64 * 1024, remaining)),
                    !buffer.isEmpty
                else { return 0 }
                var cursor = buffer.startIndex
                while cursor < buffer.endIndex {
                    let end =
                        buffer.range(of: newline, in: cursor..<buffer.endIndex)?.lowerBound ?? buffer.endIndex
                    if row.count + end - cursor > maxLine { skipping = true }
                    if !skipping { row.append(buffer[cursor..<end]) }
                    if end < buffer.endIndex {
                        if skipping || !row.isEmpty { receive(skipping ? nil : row) }
                        row.removeAll(keepingCapacity: true)
                        skipping = false
                    }
                    cursor = end + 1
                }
                return buffer.count
            }
            guard bytes > 0 else { break }
            remaining -= bytes
        }
        if size != nil && remaining > 0 { throw Failure.corrupt }
        if size == nil && remaining == 0 { throw Failure.limit }
        if skipping || !row.isEmpty {
            receive(skipping ? nil : row)
            return false
        }
        return true
    }
}
