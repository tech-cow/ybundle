import AppKit
import Foundation

/// MP4 and animated GIF both travel as a file attachment on the pasteboard.
/// Do not replace them with plain text or the GIF's first frame.
@MainActor
enum RecordingCopy {
    enum Format: String, CaseIterable {
        case mp4 = "MP4"
        case gif = "GIF"
        var title: String { "复制 " + rawValue }
    }

    enum Failure: LocalizedError {
        case file, clipboard
        var errorDescription: String? {
            switch self {
            case .file: return "找不到完整的录屏文件"
            case .clipboard: return "无法写入剪贴板"
            }
        }
    }

    static var directory: URL {
        FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("io.github.tech-cow.ybundle.snapshot/Recordings",isDirectory:true)
    }

    private static let lastKey = "lastCompletedClip"
    private static let copiedKey = "lastCopiedClip"

    static func isFile(_ url: URL) -> Bool {
        guard url.isFileURL, FileManager.default.isReadableFile(atPath:url.path),
              let meta = try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey]) else { return false }
        return meta.isRegularFile == true && meta.isSymbolicLink != true && (meta.fileSize ?? 0) > 0
    }

    static var last: URL? {
        guard let name = UserDefaults.standard.string(forKey:lastKey),
              name.hasPrefix("录屏-"), name.hasSuffix(".mp4"), !name.contains("/") else { return nil }
        let candidate = directory.appendingPathComponent(name)
        return isFile(candidate) ? candidate : nil
    }

    static func remember(_ url: URL) {
        if isFile(url) { UserDefaults.standard.set(url.lastPathComponent, forKey:lastKey) }
    }

    static func output(stamp: String) throws -> URL {
        let fm = FileManager.default
        let dir = directory
        try fm.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        // Sweep only private export files made by this app. Never touch Movies.
        // Keep the latest attachment valid across paste, delay, and app restart.
        let protected = Set([last?.lastPathComponent,UserDefaults.standard.string(forKey:copiedKey)].compactMap{$0})
        let cutoff = Date().addingTimeInterval(-7*24*3600)
        if let entries = try? fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:[.contentModificationDateKey],options:[.skipsHiddenFiles]) {
            for file in entries where file.lastPathComponent.hasPrefix("录屏-") &&
                ["mp4","gif"].contains(file.pathExtension) && !protected.contains(file.lastPathComponent) {
                if let modified = try? file.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate,
                   modified < cutoff, isFile(file) { try? fm.removeItem(at:file) }
            }
        }
        return dir.appendingPathComponent("录屏-" + stamp + "-" + String(UUID().uuidString.prefix(8)) + ".mp4")
    }

    @discardableResult static func copy(_ format: Format, source: URL, to board: NSPasteboard) async throws -> URL {
        guard isFile(source), source.pathExtension.lowercased()=="mp4" else {throw Failure.file}
        let url: URL
        switch format {
        case .mp4: url = source
        case .gif:
            url = source.deletingPathExtension().appendingPathExtension("gif")
            if !isFile(url) {try await InlineGIF.convert(source:source,destination:url)}
        }
        try Task.checkCancellation()
        guard isFile(url) else {throw Failure.file}
        board.clearContents()
        guard board.writeObjects([url as NSURL]) else {throw Failure.clipboard}
        if board.name == NSPasteboard.Name.general {
            UserDefaults.standard.set(url.lastPathComponent,forKey:copiedKey)
        }
        return url
    }

    static func choices(target: AnyObject, action: Selector) -> NSMenu {
        let menu = NSMenu(title:"复制录屏")
        menu.autoenablesItems = false
        for (i, format) in Format.allCases.enumerated() {
            let item = NSMenuItem(title:format.title,action:action,keyEquivalent: i == 0 ? "\r" : "")
            item.keyEquivalentModifierMask = []
            item.image = NSImage(systemSymbolName:format == .mp4 ? "film" : "photo.stack",accessibilityDescription:format.rawValue)
            item.target = target
            item.representedObject = format.rawValue
            menu.addItem(item)
        }
        return menu
    }

    @MainActor private final class Probe: NSObject {
        var selected: Format?
        @objc func choose(_ item: NSMenuItem) {
            if let value = item.representedObject as? String {selected = Format(rawValue:value)}
        }
    }

    static func check(source:URL) async throws {
        let board = NSPasteboard.withUniqueName()
        defer {board.releaseGlobally()}
        let probe = Probe()
        let menu = choices(target:probe,action:#selector(Probe.choose(_:)))
        precondition(menu.items.map(\.title) == ["复制 MP4","复制 GIF"])
        print("PASS menu",menu.items.map(\.title))
        for (index, expected) in Format.allCases.enumerated() {
            probe.selected = nil
            menu.performActionForItem(at:index)
            guard let type = probe.selected, type == expected else { throw Failure.clipboard }
            let url = try await copy(type,source:source,to:board)
            let urls = board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]
            guard let actual = urls?.first, urls?.count == 1, actual.standardizedFileURL == url.standardizedFileURL,
                  actual.pathExtension == type.rawValue.lowercased(), isFile(actual) else {throw Failure.clipboard}
            print("PASS",type.rawValue, "pasteboard file",actual.lastPathComponent)
        }
        let prior = board.changeCount
        do {
            try await copy(.mp4,source:source.appendingPathExtension("missing"),to:board)
            preconditionFailure()
        } catch Failure.file {
            precondition(prior == board.changeCount)
            print("PASS missing video leaves clipboard intact")
        }
    }
}
