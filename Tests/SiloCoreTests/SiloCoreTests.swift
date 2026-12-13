import Foundation
import Testing
@testable import SiloCore

@Suite("SiloCore Tests")
struct SiloCoreTests {
    @Test("NavigationHistory back and forward behavior")
    func navigationHistory() {
        let a = URL(fileURLWithPath: "/tmp/a")
        let b = URL(fileURLWithPath: "/tmp/b")
        let c = URL(fileURLWithPath: "/tmp/c")

        var history = NavigationHistory()
        #expect(!history.canGoBack)
        #expect(!history.canGoForward)

        history.visit(a)
        #expect(history.current == a.standardizedFileURL)
        #expect(!history.canGoBack)

        history.visit(b)
        history.visit(c)
        #expect(history.canGoBack)
        #expect(!history.canGoForward)

        #expect(history.goBack() == b.standardizedFileURL)
        #expect(history.canGoForward)
        #expect(history.goBack() == a.standardizedFileURL)
        #expect(!history.canGoBack)

        #expect(history.goForward() == b.standardizedFileURL)

        // Visiting a new location clears forward stack
        let d = URL(fileURLWithPath: "/tmp/d")
        history.visit(d)
        #expect(!history.canGoForward)
        #expect(history.current == d.standardizedFileURL)
    }

    @Test("FileItem sorting with foldersFirst and sort keys")
    func fileSorting() {
        let folderA = FileItem(url: URL(fileURLWithPath: "/tmp/Beta"), name: "Beta", isDirectory: true, size: nil, modificationDate: Date(timeIntervalSince1970: 100), kind: "Folder")
        let folderB = FileItem(url: URL(fileURLWithPath: "/tmp/Alpha"), name: "Alpha", isDirectory: true, size: nil, modificationDate: Date(timeIntervalSince1970: 200), kind: "Folder")
        let file1 = FileItem(url: URL(fileURLWithPath: "/tmp/a.txt"), name: "a.txt", isDirectory: false, size: 500, modificationDate: Date(timeIntervalSince1970: 300), kind: "Plain Text")
        let file2 = FileItem(url: URL(fileURLWithPath: "/tmp/z.md"), name: "z.md", isDirectory: false, size: 100, modificationDate: Date(timeIntervalSince1970: 50), kind: "Markdown")

        let items = [file1, folderA, file2, folderB]

        // Default: name ascending, folders first
        let sortedDefault = items.sorted(by: FileSortOrder(key: .name, ascending: true, foldersFirst: true))
        #expect(sortedDefault.map(\.name) == ["Alpha", "Beta", "a.txt", "z.md"])

        // Folders first disabled: pure alphabetical
        let sortedFlat = items.sorted(by: FileSortOrder(key: .name, ascending: true, foldersFirst: false))
        #expect(sortedFlat.map(\.name) == ["a.txt", "Alpha", "Beta", "z.md"])

        // Size descending, folders first
        let sortedSize = items.sorted(by: FileSortOrder(key: .size, ascending: false, foldersFirst: true))
        let topTwoAreFolders = sortedSize.prefix(2).allSatisfy(\.isBrowsableFolder)
        #expect(topTwoAreFolders)
        #expect(sortedSize.suffix(2).map(\.name) == ["a.txt", "z.md"])
    }

    @Test("FileItem filtering is case-insensitive")
    func fileFiltering() {
        let items = [
            FileItem(url: URL(fileURLWithPath: "/tmp/README.md"), name: "README.md", isDirectory: false),
            FileItem(url: URL(fileURLWithPath: "/tmp/Spec.md"), name: "Spec.md", isDirectory: false),
            FileItem(url: URL(fileURLWithPath: "/tmp/main.swift"), name: "main.swift", isDirectory: false)
        ]

        #expect(items.filtered(by: "  ").count == 3)
        #expect(items.filtered(by: "readme").map(\.name) == ["README.md"])
        #expect(items.filtered(by: ".MD").map(\.name) == ["README.md", "Spec.md"])
    }

    @Test("FileOperations create, rename, copy, move, and collision handling")
    func fileOperationsEndToEnd() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("silo-tests-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // Create new folders with collision avoidance
        let f1 = try FileOperations.createNewFolder(in: tempRoot)
        let f2 = try FileOperations.createNewFolder(in: tempRoot)
        #expect(f1.lastPathComponent == "Untitled Folder")
        #expect(f2.lastPathComponent == "Untitled Folder 2")

        // Rename folder
        let renamed = try FileOperations.rename(item: f2, to: "Projects")
        #expect(renamed.lastPathComponent == "Projects")
        #expect(fm.fileExists(atPath: renamed.path))

        // Invalid rename throws
        #expect(throws: FileOperationError.self) {
            _ = try FileOperations.rename(item: renamed, to: "bad/name")
        }

        // Create a file and copy it into the same directory (should get " copy" suffix)
        let fileURL = tempRoot.appendingPathComponent("notes.txt")
        try "hello".write(to: fileURL, atomically: true, encoding: .utf8)

        let copies = try FileOperations.copyItems([fileURL], to: tempRoot)
        #expect(copies.first?.lastPathComponent == "notes copy.txt")

        // Move file into Projects folder
        let moved = try FileOperations.moveItems(copies, to: renamed)
        #expect(moved.first?.deletingLastPathComponent().standardizedFileURL == renamed.standardizedFileURL)
        #expect(fm.fileExists(atPath: moved[0].path))
        #expect(!fm.fileExists(atPath: copies[0].path))
    }

    @Test("PathResolver resolves directory, file, and CLI arguments")
    func pathResolver() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("silo-path-\(UUID().uuidString)", isDirectory: true)
        let subDir = tempRoot.appendingPathComponent("sub", isDirectory: true)
        try fm.createDirectory(at: subDir, withIntermediateDirectories: true)
        let fileURL = subDir.appendingPathComponent("demo.txt")
        try "x".write(to: fileURL, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(at: tempRoot) }

        let resolvedDir = PathResolver.resolve(input: "sub", relativeTo: tempRoot)
        #expect(resolvedDir?.directory == subDir.standardizedFileURL)
        #expect(resolvedDir?.selectedFile == nil)

        let resolvedFile = PathResolver.resolve(input: "sub/demo.txt", relativeTo: tempRoot)
        #expect(resolvedFile?.directory == subDir.standardizedFileURL)
        #expect(resolvedFile?.selectedFile == fileURL.standardizedFileURL)

        let cliResolved = PathResolver.resolveCLIArguments(["silo-swift", "sub"], currentDirectory: tempRoot)
        #expect(cliResolved.directory == subDir.standardizedFileURL)

        // When launched as a macOS .app bundle (cwd == "/") with no args, default to home (~)
        let appBundleResolved = PathResolver.resolveCLIArguments(
            ["silo-swift"],
            currentDirectory: URL(fileURLWithPath: "/", isDirectory: true),
            homeDirectory: tempRoot
        )
        #expect(appBundleResolved.directory == tempRoot.standardizedFileURL)
    }

    @Test("FileOperations.canDrop prevents invalid drops and allows valid moves/copies")
    func dropValidation() {
        let dirA = URL(fileURLWithPath: "/tmp/a", isDirectory: true)
        let dirAB = URL(fileURLWithPath: "/tmp/a/b", isDirectory: true)
        let dirC = URL(fileURLWithPath: "/tmp/c", isDirectory: true)
        let fileInA = URL(fileURLWithPath: "/tmp/a/file.txt")

        // Cannot drop folder onto itself or descendant
        #expect(!FileOperations.canDrop(sources: [dirA], into: dirA, isCopy: false))
        #expect(!FileOperations.canDrop(sources: [dirA], into: dirAB, isCopy: false))
        #expect(!FileOperations.canDrop(sources: [dirA], into: dirAB, isCopy: true))

        // Cannot move into same parent, but CAN copy into same parent
        #expect(!FileOperations.canDrop(sources: [fileInA], into: dirA, isCopy: false))
        #expect(FileOperations.canDrop(sources: [fileInA], into: dirA, isCopy: true))

        // Valid move into another folder
        #expect(FileOperations.canDrop(sources: [fileInA], into: dirC, isCopy: false))
    }

    @Test("FolderTreeNode resolves nested path chains lazily")
    @MainActor
    func folderTreeNodeChain() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("silo-tree-\(UUID().uuidString)", isDirectory: true)
        let deepDir = tempRoot.appendingPathComponent("a/b/c", isDirectory: true)
        try fm.createDirectory(at: deepDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let rootNode = FolderTreeNode(kind: .folder(tempRoot, displayName: "Root"))
        let section = FolderTreeNode(kind: .sectionHeader("Test"), children: [rootNode])

        #expect(!rootNode.isChildrenLoaded)
        #expect(rootNode.isExpandable(showHiddenFiles: false))

        let chain = FolderTreeNode.resolveNodeChain(for: deepDir, in: [section], showHiddenFiles: false)
        #expect(chain?.count == 5) // section, Root, a, b, c
        #expect(chain?.last?.url?.standardizedFileURL == deepDir.standardizedFileURL)
    }

    @Test("FavoritesStore persists add, remove, toggle, and reorder")
    @MainActor
    func favoritesStorePersistence() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("silo-favs-\(UUID().uuidString)", isDirectory: true)
        let dir1 = tempRoot.appendingPathComponent("One", isDirectory: true)
        let dir2 = tempRoot.appendingPathComponent("Two", isDirectory: true)
        try fm.createDirectory(at: dir1, withIntermediateDirectories: true)
        try fm.createDirectory(at: dir2, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let suiteName = "silo.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = FavoritesStore(defaults: defaults, storageKey: "favs")
        #expect(store.add(dir1))
        #expect(!store.add(dir1)) // no duplicates
        #expect(store.add(dir2, at: 0))
        #expect(store.contains(dir1))
        #expect(store.urls.first == dir2.standardizedFileURL)

        // Reload from same UserDefaults to verify persistence
        let reloaded = FavoritesStore(defaults: defaults, storageKey: "favs")
        #expect(reloaded.contains(dir1))
        #expect(reloaded.contains(dir2))
        #expect(reloaded.urls.first == dir2.standardizedFileURL)

        // Toggle removes existing favorite
        #expect(!reloaded.toggle(dir2))
        #expect(!reloaded.contains(dir2))
    }

    @Test("FavoritesStore posts change notifications for cross-window sync")
    @MainActor
    func favoritesStorePostsNotifications() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("silo-favs-notify-\(UUID().uuidString)", isDirectory: true)
        let dir1 = tempRoot.appendingPathComponent("Alpha", isDirectory: true)
        try fm.createDirectory(at: dir1, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let suiteName = "silo.test.notify.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        final class Counter: @unchecked Sendable {
            var value = 0
        }

        let store = FavoritesStore(defaults: defaults, storageKey: "favs")
        let counter = Counter()
        let token = NotificationCenter.default.addObserver(
            forName: FavoritesStore.didChangeNotification,
            object: store,
            queue: nil
        ) { _ in
            counter.value += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }

        #expect(store.add(dir1))
        #expect(counter.value == 1)

        // Duplicate add should not fire notification
        #expect(!store.add(dir1))
        #expect(counter.value == 1)

        #expect(store.remove(dir1))
        #expect(counter.value == 2)
    }
}
