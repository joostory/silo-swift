import AppKit
import Foundation

@MainActor
final class ClipboardManager {
    static let shared = ClipboardManager()
    static let didChangeNotification = Notification.Name("SiloClipboardDidChange")

    private var cutChangeCount: Int?
    private var internalCutURLs: Set<URL> = []

    private init() {}

    var cutURLs: Set<URL> {
        guard let cutChangeCount,
              NSPasteboard.general.changeCount == cutChangeCount else {
            internalCutURLs.removeAll()
            self.cutChangeCount = nil
            return []
        }
        return internalCutURLs
    }

    var isCutOperation: Bool {
        !cutURLs.isEmpty
    }

    func copy(urls: [URL]) {
        guard !urls.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
        internalCutURLs.removeAll()
        cutChangeCount = nil
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    func cut(urls: [URL]) {
        guard !urls.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
        internalCutURLs = Set(urls.map(\.standardizedFileURL))
        cutChangeCount = pb.changeCount
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    func pasteboardFileURLs() -> [URL] {
        let pb = NSPasteboard.general
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        guard let objects = pb.readObjects(forClasses: [NSURL.self], options: options) as? [URL] else {
            return []
        }
        return objects.map(\.standardizedFileURL)
    }

    func clearCutState() {
        internalCutURLs.removeAll()
        cutChangeCount = nil
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    func copyPaths(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let joined = urls.map { $0.standardizedFileURL.path }.joined(separator: "\n")
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(joined, forType: .string)
        internalCutURLs.removeAll()
        cutChangeCount = nil
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}
