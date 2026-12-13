import Foundation

public struct FileItem: Identifiable, Hashable, Sendable {
    public var id: URL { url }
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isHidden: Bool
    public let isSymbolicLink: Bool
    public let size: Int64?
    public let modificationDate: Date?
    public let kind: String

    /// True if this item should be navigated into as a folder (directories that are not app/document packages).
    public var isBrowsableFolder: Bool {
        isDirectory && !isPackage
    }

    public init(
        url: URL,
        name: String,
        isDirectory: Bool,
        isPackage: Bool = false,
        isHidden: Bool = false,
        isSymbolicLink: Bool = false,
        size: Int64? = nil,
        modificationDate: Date? = nil,
        kind: String = ""
    ) {
        self.url = url
        self.name = name
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isHidden = isHidden
        self.isSymbolicLink = isSymbolicLink
        self.size = size
        self.modificationDate = modificationDate
        self.kind = kind
    }

    public static func from(url: URL) -> FileItem {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isPackageKey,
            .isHiddenKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .contentModificationDateKey,
            .localizedTypeDescriptionKey,
            .localizedNameKey
        ]

        let values = try? url.resourceValues(forKeys: keys)
        let isDir = values?.isDirectory ?? false
        let isPkg = values?.isPackage ?? false
        let name = url.lastPathComponent
        let isHidden = (values?.isHidden ?? false) || name.hasPrefix(".")
        let isSymlink = values?.isSymbolicLink ?? false
        let size: Int64? = (isDir && !isPkg) ? nil : values?.fileSize.map { Int64($0) }
        let modDate = values?.contentModificationDate
        let kind = values?.localizedTypeDescription ?? (isDir ? "Folder" : "Document")

        return FileItem(
            url: url,
            name: name,
            isDirectory: isDir,
            isPackage: isPkg,
            isHidden: isHidden,
            isSymbolicLink: isSymlink,
            size: size,
            modificationDate: modDate,
            kind: kind
        )
    }
}

public enum FileSortKey: String, CaseIterable, Sendable {
    case name
    case size
    case dateModified
    case kind
}

public struct FileSortOrder: Equatable, Sendable {
    public var key: FileSortKey
    public var ascending: Bool
    public var foldersFirst: Bool

    public init(key: FileSortKey = .name, ascending: Bool = true, foldersFirst: Bool = true) {
        self.key = key
        self.ascending = ascending
        self.foldersFirst = foldersFirst
    }

    public mutating func toggleOrSelect(key newKey: FileSortKey) {
        if key == newKey {
            ascending.toggle()
        } else {
            key = newKey
            ascending = true
        }
    }
}

public extension Array where Element == FileItem {
    func filtered(by query: String) -> [FileItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return self }
        return filter { item in
            item.name.localizedCaseInsensitiveContains(trimmed)
        }
    }

    func sorted(by order: FileSortOrder) -> [FileItem] {
        sorted { lhs, rhs in
            if order.foldersFirst && lhs.isBrowsableFolder != rhs.isBrowsableFolder {
                return lhs.isBrowsableFolder
            }

            let comparison: ComparisonResult
            switch order.key {
            case .name:
                comparison = lhs.name.localizedStandardCompare(rhs.name)
            case .size:
                let lSize = lhs.size ?? -1
                let rSize = rhs.size ?? -1
                if lSize == rSize {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lSize < rSize ? .orderedAscending : .orderedDescending
                }
            case .dateModified:
                let lDate = lhs.modificationDate ?? .distantPast
                let rDate = rhs.modificationDate ?? .distantPast
                if lDate == rDate {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = lDate < rDate ? .orderedAscending : .orderedDescending
                }
            case .kind:
                let kindCmp = lhs.kind.localizedStandardCompare(rhs.kind)
                if kindCmp == .orderedSame {
                    comparison = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    comparison = kindCmp
                }
            }

            if order.ascending {
                return comparison == .orderedAscending
            } else {
                return comparison == .orderedDescending
            }
        }
    }
}

public enum DirectoryLoader {
    private static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey,
        .isPackageKey,
        .isHiddenKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .contentModificationDateKey,
        .localizedTypeDescriptionKey
    ]

    public static func loadItems(
        in directory: URL,
        showHiddenFiles: Bool
    ) throws -> [FileItem] {
        let options: FileManager.DirectoryEnumerationOptions = showHiddenFiles ? [] : [.skipsHiddenFiles]
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: resourceKeys,
            options: options
        )

        return urls.compactMap { url in
            let name = url.lastPathComponent
            if !showHiddenFiles && name.hasPrefix(".") {
                return nil
            }
            return FileItem.from(url: url)
        }
    }

    public static func loadSubdirectories(
        in directory: URL,
        showHiddenFiles: Bool
    ) -> [URL] {
        let options: FileManager.DirectoryEnumerationOptions = showHiddenFiles ? [] : [.skipsHiddenFiles]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isHiddenKey],
            options: options
        ) else {
            return []
        }

        let dirs = urls.filter { url in
            let name = url.lastPathComponent
            if !showHiddenFiles && name.hasPrefix(".") {
                return false
            }
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else {
                return false
            }
            return (values.isDirectory ?? false) && !(values.isPackage ?? false)
        }

        return dirs.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
    }

    public static func hasSubdirectories(
        in directory: URL,
        showHiddenFiles: Bool
    ) -> Bool {
        let options: FileManager.DirectoryEnumerationOptions = showHiddenFiles
            ? [.skipsSubdirectoryDescendants]
            : [.skipsHiddenFiles, .skipsSubdirectoryDescendants]

        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: options
        ) else {
            return false
        }

        for case let url as URL in enumerator {
            if !showHiddenFiles && url.lastPathComponent.hasPrefix(".") {
                continue
            }
            if let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
               (values.isDirectory ?? false),
               !(values.isPackage ?? false) {
                return true
            }
        }
        return false
    }
}
