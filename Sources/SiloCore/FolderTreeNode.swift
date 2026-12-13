import Foundation

@MainActor
public final class FolderTreeNode {
    public enum Kind: Sendable, Equatable {
        case sectionHeader(String)
        case folder(URL, displayName: String?)
    }

    public let kind: Kind
    public weak var parent: FolderTreeNode?
    private var loadedChildren: [FolderTreeNode]?

    public init(kind: Kind, parent: FolderTreeNode? = nil, children: [FolderTreeNode]? = nil) {
        self.kind = kind
        self.parent = parent
        if let children {
            for child in children {
                child.parent = self
            }
            self.loadedChildren = children
        }
    }

    public var isSectionHeader: Bool {
        if case .sectionHeader = kind { return true }
        return false
    }

    public var url: URL? {
        if case .folder(let url, _) = kind { return url }
        return nil
    }

    public var displayName: String {
        switch kind {
        case .sectionHeader(let title):
            return title
        case .folder(let url, let customName):
            if let customName { return customName }
            let name = url.lastPathComponent
            return name.isEmpty ? url.path : name
        }
    }

    public var isChildrenLoaded: Bool {
        loadedChildren != nil
    }

    public func isExpandable(showHiddenFiles: Bool) -> Bool {
        if isSectionHeader {
            return !(loadedChildren?.isEmpty ?? true)
        }
        if let loadedChildren {
            return !loadedChildren.isEmpty
        }
        // Optimistically treat unloaded folders as expandable so we never scan
        // protected folders (Desktop/Documents/Downloads) or slow volumes on launch.
        return url != nil
    }

    public func children(showHiddenFiles: Bool) -> [FolderTreeNode] {
        if let loadedChildren {
            return loadedChildren
        }
        guard let url else { return [] }
        let subdirs = DirectoryLoader.loadSubdirectories(in: url, showHiddenFiles: showHiddenFiles)
        let nodes = subdirs.map { FolderTreeNode(kind: .folder($0, displayName: nil), parent: self) }
        self.loadedChildren = nodes
        return nodes
    }

    public func invalidateChildren() {
        if isSectionHeader { return }
        loadedChildren = nil
    }

    /// Refreshes loaded children in-place, preserving existing child nodes whose URLs still exist
    /// so `NSOutlineView` keeps their expanded state.
    public func refreshLoadedChildren(showHiddenFiles: Bool) {
        if isSectionHeader {
            for child in loadedChildren ?? [] {
                child.refreshLoadedChildren(showHiddenFiles: showHiddenFiles)
            }
            return
        }
        guard let url else { return }
        guard let existing = loadedChildren else {
            return
        }

        let existingByURL = Dictionary(
            uniqueKeysWithValues: existing.compactMap { node -> (URL, FolderTreeNode)? in
                guard let u = node.url?.standardizedFileURL else { return nil }
                return (u, node)
            }
        )

        let subdirs = DirectoryLoader.loadSubdirectories(in: url, showHiddenFiles: showHiddenFiles)
        let updated: [FolderTreeNode] = subdirs.map { subdir in
            let std = subdir.standardizedFileURL
            if let reused = existingByURL[std] {
                return reused
            }
            return FolderTreeNode(kind: .folder(std, displayName: nil), parent: self)
        }
        self.loadedChildren = updated
    }

    public static func buildDefaultRoots(favoriteURLs: [URL]? = nil) -> [FolderTreeNode] {
        let fm = FileManager.default
        let favURLs = favoriteURLs ?? FavoritesStore.defaultFavorites()

        let favoriteNodes: [FolderTreeNode] = favURLs.map { url in
            let std = url.standardizedFileURL
            let label = std.lastPathComponent.isEmpty ? std.path : std.lastPathComponent
            return FolderTreeNode(kind: .folder(std, displayName: label))
        }

        let favoritesSection = FolderTreeNode(
            kind: .sectionHeader("Favorites"),
            children: favoriteNodes
        )

        var volumeNodes: [FolderTreeNode] = []
        let volumeURLs = fm.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeNameKey, .volumeIsBrowsableKey],
            options: [.skipHiddenVolumes]
        ) ?? [URL(fileURLWithPath: "/", isDirectory: true)]

        for volURL in volumeURLs {
            let values = try? volURL.resourceValues(forKeys: [.volumeNameKey, .volumeIsBrowsableKey])
            if let browsable = values?.volumeIsBrowsable, !browsable {
                continue
            }
            let volName = values?.volumeName ?? (volURL.path == "/" ? "Macintosh HD" : volURL.lastPathComponent)
            volumeNodes.append(FolderTreeNode(kind: .folder(volURL.standardizedFileURL, displayName: volName)))
        }

        if volumeNodes.isEmpty {
            volumeNodes.append(FolderTreeNode(kind: .folder(URL(fileURLWithPath: "/", isDirectory: true), displayName: "Macintosh HD")))
        }

        let volumesSection = FolderTreeNode(
            kind: .sectionHeader("Volumes"),
            children: volumeNodes
        )

        return [favoritesSection, volumesSection]
    }

    /// Finds the best root folder node whose path is a prefix of `targetURL` (longest path wins),
    /// and returns the chain of nodes from the section header down to `targetURL`.
    public static func resolveNodeChain(
        for targetURL: URL,
        in roots: [FolderTreeNode],
        showHiddenFiles: Bool
    ) -> [FolderTreeNode]? {
        let targetStd = targetURL.standardizedFileURL
        let targetPath = targetStd.path

        var bestMatch: (section: FolderTreeNode, root: FolderTreeNode, pathLength: Int)?

        for section in roots {
            let candidates = section.isSectionHeader ? section.children(showHiddenFiles: showHiddenFiles) : [section]
            for root in candidates {
                guard let rootURL = root.url?.standardizedFileURL else { continue }
                let rootPath = rootURL.path
                let isExact = targetPath == rootPath
                let isDescendant: Bool
                if rootPath == "/" {
                    isDescendant = targetPath.hasPrefix("/")
                } else {
                    isDescendant = targetPath.hasPrefix(rootPath + "/")
                }

                if isExact || isDescendant {
                    let len = rootPath.count
                    if bestMatch == nil || len > bestMatch!.pathLength {
                        bestMatch = (section, root, len)
                    }
                }
            }
        }

        guard let match = bestMatch, let rootURL = match.root.url?.standardizedFileURL else {
            return nil
        }

        var chain: [FolderTreeNode] = []
        if match.section.isSectionHeader {
            chain.append(match.section)
        }
        chain.append(match.root)

        if targetPath == rootURL.path {
            return chain
        }

        // Compute relative path components from rootURL to targetStd
        let relativePath: String
        if rootURL.path == "/" {
            relativePath = String(targetPath.dropFirst())
        } else {
            relativePath = String(targetPath.dropFirst(rootURL.path.count + 1))
        }

        let components = relativePath.split(separator: "/").map(String.init)
        var current = match.root

        for component in components {
            let children = current.children(showHiddenFiles: showHiddenFiles)
            if let next = children.first(where: { $0.url?.lastPathComponent == component }) {
                chain.append(next)
                current = next
            } else {
                // Target might be a hidden folder when hidden files are off, or newly created;
                // stop expanding at the deepest visible ancestor.
                break
            }
        }

        return chain
    }
}
