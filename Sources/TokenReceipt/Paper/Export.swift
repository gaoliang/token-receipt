import AppKit
import ReceiptCore
import Thermal

enum Destination: String, Codable, CaseIterable {
    case copy
    case file
    case both

    var title: String {
        switch self {
        case .copy: return L10n.text(chineseTitle, "Copy image")
        case .file: return L10n.text(chineseTitle, "Save to Downloads")
        case .both: return L10n.text(chineseTitle, "Copy and save")
        }
    }

    var chineseTitle: String {
        switch self {
        case .copy: return "复制图片"
        case .file: return "存到下载文件夹"
        case .both: return "复制并保存"
        }
    }
}

@MainActor protocol Clipboard: AnyObject {
    var count: Int { get }

    func put(_ bytes: Data, expect: Int) -> Bool
}

@MainActor final class Paste: Clipboard {
    let board: NSPasteboard

    init(_ b: NSPasteboard) { board = b }
    var count: Int { board.changeCount }

    func put(_ bytes: Data, expect: Int) -> Bool {
        let item = NSPasteboardItem()
        guard item.setData(bytes, forType: .png), count == expect else { return false }
        board.clearContents()
        return board.writeObjects([item])
    }
}

@MainActor final class MemoryBoard: Clipboard {
    var count = 0
    var data: Data?

    func put(_ bytes: Data, expect: Int) -> Bool {
        guard count == expect else { return false }
        data = bytes
        count += 1
        return true
    }
}

struct ResultSlip {
    var file: URL?
    var copied = false
    var error = ""
    var success: Bool { file != nil || copied }
}

func writeDownload(_ data: Data, _ directory: URL, _ now: Date) throws -> URL {
    let stamp = dateText(now, "yyyyMMdd-HHmmss", .current)
    let stem = L10n.text("Token 小票-", "Token Receipt-") + stamp
    for n in 1...999 {
        let file = directory.appendingPathComponent(stem + (n > 1 ? "-\(n)" : "") + ".png")
        do {
            try data.write(to: file, options: .withoutOverwriting)
            return file
        } catch CocoaError.fileWriteFileExists { continue }
    }
    throw CocoaError(.fileWriteFileExists)
}

@MainActor final class Exporter {
    let board: Clipboard
    let folder: URL
    var pending: Task<Data?, Never>?, version: UUID?, busy = false, now: () -> Date = { Date() }

    init(_ board: Clipboard, _ folder: URL) {
        self.board = board
        self.folder = folder
    }

    func prepare(_ p: Paper?) {
        if !busy { pending?.cancel() }
        version = p?.version
        pending = nil
        guard let p, p.body.printable else { return }
        let photo = ReceiptPhoto(master: p.master)
        pending = Task.detached(priority: .utility) {
            Task.isCancelled ? nil : photo.encoded()
        }
    }

    func exportReceipt(_ p: Paper, _ dest: Destination, tear: Bool, done: @escaping (ResultSlip) -> Void) {
        guard !busy, version == p.version, let task = pending else { return }
        busy = true
        let expected = dest == .file ? -1 : board.count
        let at = now()
        Task {
            var result = ResultSlip()
            defer {
                busy = false
                done(result)
            }
            guard let bytes = await task.value else {
                result.error = L10n.text("图片编码失败，请重试", "Could not encode the image. Try again.")
                return
            }
            if tear && version != p.version { return }
            if dest != .copy {
                let root = folder
                result.file = await Task.detached { try? writeDownload(bytes, root, at) }.value
                if result.file == nil { result.error = L10n.text("无法写入下载文件夹", "Cannot save to Downloads") }
            }
            if tear && version != p.version { return }
            if dest != .file {
                result.copied = board.put(bytes, expect: expected)
                if !result.copied {
                    result.error +=
                        result.error.isEmpty
                        ? L10n.text("剪贴板已变化，未复制", "Clipboard changed. Image not copied.")
                        : L10n.text("，未复制", ". Image not copied.")
                }
            }
        }
    }
}
