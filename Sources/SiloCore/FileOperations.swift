import Foundation

public enum FileOperationError: LocalizedError, Sendable {
    case invalidName(String)
    case destinationExists(URL)
    case operationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidName(let name):
            return "Invalid file name: \"\(name)\""
        case .destinationExists(let url):
            return "An item named \"\(url.lastPathComponent)\" already exists."
        case .operationFailed(let message):
            return message
        }
    }
}

public enum FileOperations {
    public static func createNewFolder(
        in directory: URL,
        baseName: String = "Untitled Folder"
    ) throws -> URL {
        let targetURL = uniqueDestinationURL(forName: baseName, in: directory, copySuffix: false)
        try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: false)
        return targetURL
    }

    public static func rename(item: URL, to newName: String) throws -> URL {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains("/"),
              trimmed != ".",
              trimmed != ".." else {
            throw FileOperationError.invalidName(newName)
        }

        let destination = item.deletingLastPathComponent().appendingPathComponent(trimmed)
        if destination.standardizedFileURL == item.standardizedFileURL {
            return item
        }

        // Allow case-only rename on case-insensitive filesystems (APFS default)
        let isCaseOnlyChange = item.lastPathComponent.lowercased() == trimmed.lowercased()
            && item.lastPathComponent != trimmed

        if !isCaseOnlyChange && FileManager.default.fileExists(atPath: destination.path) {
            throw FileOperationError.destinationExists(destination)
        }

        try FileManager.default.moveItem(at: item, to: destination)
        return destination
    }

    @discardableResult
    public static func copyItems(_ items: [URL], to destinationDirectory: URL) throws -> [URL] {
        var created: [URL] = []
        for source in items {
            let dest = uniqueDestinationURL(
                forName: source.lastPathComponent,
                in: destinationDirectory,
                copySuffix: true
            )
            try FileManager.default.copyItem(at: source, to: dest)
            created.append(dest)
        }
        return created
    }

    @discardableResult
    public static func moveItems(_ items: [URL], to destinationDirectory: URL) throws -> [URL] {
        var moved: [URL] = []
        let destStd = destinationDirectory.standardizedFileURL
        for source in items {
            let sourceParent = source.deletingLastPathComponent().standardizedFileURL
            if sourceParent == destStd {
                moved.append(source)
                continue
            }
            let dest = uniqueDestinationURL(
                forName: source.lastPathComponent,
                in: destinationDirectory,
                copySuffix: false
            )
            try FileManager.default.moveItem(at: source, to: dest)
            moved.append(dest)
        }
        return moved
    }

    public static func trashItems(_ items: [URL]) throws {
        for item in items {
            var resultingURL: NSURL?
            try FileManager.default.trashItem(at: item, resultingItemURL: &resultingURL)
        }
    }

    /// Validates whether `sources` can be dropped into `destinationDirectory`.
    /// Prevents dropping a directory onto itself or into any of its descendants,
    /// and prevents no-op moves into the same parent directory.
    public static func canDrop(sources: [URL], into destinationDirectory: URL, isCopy: Bool) -> Bool {
        guard !sources.isEmpty else { return false }
        let destPath = destinationDirectory.standardizedFileURL.path

        for source in sources {
            let srcStd = source.standardizedFileURL
            let srcPath = srcStd.path

            // Cannot drop an item onto itself or into its own descendant
            if destPath == srcPath || destPath.hasPrefix(srcPath + "/") {
                return false
            }

            // Moving into the exact same parent directory is a no-op
            if !isCopy && srcStd.deletingLastPathComponent().standardizedFileURL.path == destPath {
                return false
            }
        }
        return true
    }

    public static func uniqueDestinationURL(
        forName name: String,
        in directory: URL,
        copySuffix: Bool
    ) -> URL {
        let fm = FileManager.default
        let direct = directory.appendingPathComponent(name)
        if !fm.fileExists(atPath: direct.path) {
            return direct
        }

        let nsName = name as NSString
        let ext = nsName.pathExtension
        let stem = ext.isEmpty ? name : nsName.deletingPathExtension

        if copySuffix {
            let firstCopyName = ext.isEmpty ? "\(stem) copy" : "\(stem) copy.\(ext)"
            let firstCopyURL = directory.appendingPathComponent(firstCopyName)
            if !fm.fileExists(atPath: firstCopyURL.path) {
                return firstCopyURL
            }
            var index = 2
            while true {
                let candidateName = ext.isEmpty ? "\(stem) copy \(index)" : "\(stem) copy \(index).\(ext)"
                let candidateURL = directory.appendingPathComponent(candidateName)
                if !fm.fileExists(atPath: candidateURL.path) {
                    return candidateURL
                }
                index += 1
            }
        } else {
            var index = 2
            while true {
                let candidateName = ext.isEmpty ? "\(stem) \(index)" : "\(stem) \(index).\(ext)"
                let candidateURL = directory.appendingPathComponent(candidateName)
                if !fm.fileExists(atPath: candidateURL.path) {
                    return candidateURL
                }
                index += 1
            }
        }
    }
}
