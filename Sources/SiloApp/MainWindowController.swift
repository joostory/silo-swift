import AppKit
import Quartz
import SiloCore

private final class QuickLookItem: NSObject, QLPreviewItem, @unchecked Sendable {
    let previewItemURL: URL?

    init(url: URL) {
        self.previewItemURL = url
    }
}

private final class SiloWindow: NSWindow {
    var onNavigateBack: (() -> Void)?
    var onNavigateForward: (() -> Void)?

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .otherMouseDown:
            if event.buttonNumber == 3 {
                onNavigateBack?()
                return
            } else if event.buttonNumber == 4 {
                onNavigateForward?()
                return
            }
        case .otherMouseUp:
            if event.buttonNumber == 3 || event.buttonNumber == 4 {
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }

    override func swipe(with event: NSEvent) {
        if event.deltaX > 0 {
            onNavigateBack?()
            return
        } else if event.deltaX < 0 {
            onNavigateForward?()
            return
        }
        super.swipe(with: event)
    }
}

@MainActor
final class MainWindowController: NSWindowController {
    private static let windowFrameAutosaveName = NSWindow.FrameAutosaveName("SiloMainWindow")

    private let topBar = TopBarView()
    private let splitView = NSSplitView()
    private let folderTreeVC = FolderTreeViewController()
    private let fileListVC = FileListViewController()

    private var history = NavigationHistory()
    private let watcher = DirectoryWatcher()
    private let favoritesStore: FavoritesStore
    private var showHiddenFiles = false
    private var previewItems: [QuickLookItem] = []
    private weak var previewPanel: QLPreviewPanel?
    private var infoPanels: [FileInfoPanelController] = []

    var onOpenNewWindow: ((URL) -> Void)?
    var onWillClose: ((MainWindowController) -> Void)?

    var currentDirectory: URL? {
        history.current
    }

    init(
        initialTarget: ResolvedTarget,
        favoritesStore: FavoritesStore = FavoritesStore(),
        cascadingFrom referenceWindow: NSWindow? = nil
    ) {
        self.favoritesStore = favoritesStore

        let window = SiloWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 640, height: 420)
        window.title = "Silo"
        window.tabbingMode = .disallowed

        if let referenceWindow {
            let nextTopLeft = referenceWindow.cascadeTopLeft(from: .zero)
            window.setFrame(NSRect(origin: .zero, size: referenceWindow.frame.size), display: false)
            window.cascadeTopLeft(from: nextTopLeft)
        } else if !window.setFrameUsingName(Self.windowFrameAutosaveName) {
            window.center()
        }

        super.init(window: window)
        window.delegate = self
        window.onNavigateBack = { [weak self] in self?.navigateBack(nil) }
        window.onNavigateForward = { [weak self] in self?.navigateForward(nil) }
        setupUI()
        observeSharedState()
        navigate(to: initialTarget.directory, recordHistory: true, selecting: initialTarget.selectedFile, syncTree: true)
        fileListVC.focus()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        folderTreeVC.delegate = self
        fileListVC.delegate = self
        folderTreeVC.updateFavorites(favoritesStore.urls)

        splitView.isVertical = true
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.translatesAutoresizingMaskIntoConstraints = false

        let leftView = folderTreeVC.view
        let rightView = fileListVC.view
        splitView.addArrangedSubview(leftView)
        splitView.addArrangedSubview(rightView)
        splitView.setHoldingPriority(.defaultLow + 1, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        splitView.autosaveName = "SiloMainSplitView"

        contentView.addSubview(topBar)
        contentView.addSubview(splitView)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: contentView.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            splitView.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            splitView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            splitView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])

        // Ensure sensible initial sidebar width if no autosaved width exists yet
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let leftWidth = self.folderTreeVC.view.frame.width
            if leftWidth < 160 || leftWidth > 540 {
                self.splitView.setPosition(240, ofDividerAt: 0)
            }
        }

        topBar.onBack = { [weak self] in self?.navigateBack(nil) }
        topBar.onForward = { [weak self] in self?.navigateForward(nil) }
        topBar.onUp = { [weak self] in self?.navigateUp(nil) }
        topBar.onNavigateToURL = { [weak self] url in
            self?.navigate(to: url, recordHistory: true, syncTree: true)
        }
        topBar.onSubmitPathString = { [weak self] input in
            self?.navigateToPathInput(input)
        }
        topBar.onFilterChanged = { [weak self] query in
            self?.fileListVC.filterQuery = query
        }
        topBar.onFilterCancelled = { [weak self] in
            self?.fileListVC.focus()
        }
        topBar.onToggleFoldersFirst = { [weak self] in
            self?.toggleFoldersFirst(nil)
        }
        topBar.onToggleHiddenFiles = { [weak self] in
            self?.toggleHiddenFiles(nil)
        }
        topBar.onToggleFavorite = { [weak self] in
            self?.toggleCurrentFolderFavorite(nil)
        }

        topBar.updateToggleState(
            foldersFirst: fileListVC.sortOrder.foldersFirst,
            showHiddenFiles: showHiddenFiles
        )
    }

    private func observeSharedState() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleFavoritesDidChange(_:)),
            name: FavoritesStore.didChangeNotification,
            object: favoritesStore
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleClipboardDidChange(_:)),
            name: ClipboardManager.didChangeNotification,
            object: ClipboardManager.shared
        )
    }

    @objc private func handleFavoritesDidChange(_ notification: Notification) {
        folderTreeVC.updateFavorites(favoritesStore.urls)
        if let current = currentDirectory {
            topBar.updateFavoriteState(isFavorite: favoritesStore.contains(current))
        }
    }

    @objc private func handleClipboardDidChange(_ notification: Notification) {
        fileListVC.refreshVisualState()
    }

    // MARK: - Navigation

    func navigate(
        to directory: URL,
        recordHistory: Bool,
        selecting targetFile: URL? = nil,
        syncTree: Bool
    ) {
        let stdDir = directory.standardizedFileURL

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: stdDir.path, isDirectory: &isDir),
              isDir.boolValue else {
            showError("Folder not found: \(stdDir.path)")
            return
        }

        if recordHistory {
            history.visit(stdDir)
        }

        topBar.clearFilter()
        fileListVC.showHiddenFiles = showHiddenFiles
        fileListVC.loadDirectory(stdDir, selecting: targetFile, preservingSelection: false)

        if syncTree {
            folderTreeVC.syncSelection(to: stdDir)
        }

        window?.title = stdDir.lastPathComponent.isEmpty ? "/" : stdDir.lastPathComponent
        window?.representedURL = stdDir

        topBar.updateNavigationState(
            canGoBack: history.canGoBack,
            canGoForward: history.canGoForward,
            canGoUp: PathResolver.parentDirectory(of: stdDir) != nil,
            currentURL: stdDir
        )
        topBar.updateFavoriteState(isFavorite: favoritesStore.contains(stdDir))

        watcher.watch(directory: stdDir) { [weak self] in
            self?.handleExternalDirectoryChange()
        }

        refreshQuickLookIfVisible()
    }

    private func navigateToPathInput(_ input: String) {
        let base = currentDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        guard let resolved = PathResolver.resolve(input: input, relativeTo: base) else {
            NSSound.beep()
            showError("Path does not exist: \(input)")
            if let currentDirectory {
                topBar.pathBar.setURL(currentDirectory)
            }
            return
        }
        navigate(to: resolved.directory, recordHistory: true, selecting: resolved.selectedFile, syncTree: true)
        fileListVC.focus()
    }

    private func handleExternalDirectoryChange() {
        guard let dir = currentDirectory else { return }
        fileListVC.loadDirectory(dir, preservingSelection: true)
        folderTreeVC.refreshDirectory(dir)
    }

    // MARK: - Focus & Active Target Helpers

    private var isTreeFocused: Bool {
        guard let firstResponder = window?.firstResponder as? NSView else { return false }
        return firstResponder === folderTreeVC.outlineView || firstResponder.isDescendant(of: folderTreeVC.view)
    }

    private func activeSelectedURLs() -> [URL] {
        if isTreeFocused {
            return folderTreeVC.selectedFolderURL.map { [$0] } ?? []
        }
        return fileListVC.selectedItems.map(\.url)
    }

    // MARK: - Menu & Keyboard Actions

    @objc func navigateBack(_ sender: Any?) {
        guard let previous = history.goBack() else { return }
        navigate(to: previous, recordHistory: false, syncTree: true)
    }

    @objc func navigateForward(_ sender: Any?) {
        guard let next = history.goForward() else { return }
        navigate(to: next, recordHistory: false, syncTree: true)
    }

    @objc func navigateUp(_ sender: Any?) {
        guard let current = currentDirectory,
              let parent = PathResolver.parentDirectory(of: current) else { return }
        navigate(to: parent, recordHistory: true, selecting: current, syncTree: true)
    }

    @objc func openSelected(_ sender: Any?) {
        if isTreeFocused {
            if let url = folderTreeVC.selectedFolderURL {
                navigate(to: url, recordHistory: true, syncTree: false)
                fileListVC.focus()
            }
        } else {
            fileListVC.openSelectedItems()
        }
    }

    @objc func toggleQuickLook(_ sender: Any?) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists() && panel.isVisible {
            panel.orderOut(nil)
            return
        }
        let urls = activeSelectedURLs()
        guard !urls.isEmpty else { return }
        previewItems = urls.map { QuickLookItem(url: $0) }
        panel.makeKeyAndOrderFront(nil)
        panel.reloadData()
    }

    private func refreshQuickLookIfVisible() {
        guard let panel = previewPanel,
              panel.isVisible else {
            return
        }
        let urls = activeSelectedURLs()
        previewItems = urls.map { QuickLookItem(url: $0) }
        panel.reloadData()
    }

    @objc func showInfo(_ sender: Any?) {
        let urls = activeSelectedURLs()
        let target = urls.first ?? currentDirectory
        guard let url = target else { return }
        openInfoPanel(for: url)
    }

    private func openInfoPanel(for url: URL) {
        let panelController = FileInfoPanelController(url: url)
        infoPanels.append(panelController)
        if let panelWindow = panelController.window {
            NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: panelWindow,
                queue: .main
            ) { [weak self, weak panelController] _ in
                Task { @MainActor [weak self, weak panelController] in
                    guard let self, let panelController else { return }
                    self.infoPanels.removeAll { $0 === panelController }
                }
            }
        }
        panelController.showWindow(nil)
    }

    @objc func newFolder(_ sender: Any?) {
        let targetDir: URL?
        if isTreeFocused {
            targetDir = folderTreeVC.selectedFolderURL ?? currentDirectory
        } else {
            targetDir = currentDirectory
        }
        guard let dir = targetDir else { return }
        createNewFolder(in: dir)
    }

    @objc func renameSelected(_ sender: Any?) {
        if isTreeFocused {
            if let url = folderTreeVC.selectedFolderURL {
                promptRenameForFolder(url)
            }
        } else {
            fileListVC.beginInlineRenameForSelectedItem()
        }
    }

    @objc func copy(_ sender: Any?) {
        let urls = activeSelectedURLs()
        guard !urls.isEmpty else { return }
        ClipboardManager.shared.copy(urls: urls)
        fileListVC.refreshVisualState()
    }

    @objc func cut(_ sender: Any?) {
        let urls = activeSelectedURLs()
        guard !urls.isEmpty else { return }
        ClipboardManager.shared.cut(urls: urls)
        fileListVC.refreshVisualState()
    }

    @objc func paste(_ sender: Any?) {
        let targetDir = isTreeFocused
            ? (folderTreeVC.selectedFolderURL ?? currentDirectory)
            : currentDirectory
        guard let dir = targetDir else { return }
        pasteInto(directory: dir)
    }

    @objc func copyFullPath(_ sender: Any?) {
        let urls = activeSelectedURLs()
        if !urls.isEmpty {
            ClipboardManager.shared.copyPaths(urls)
        } else if let current = currentDirectory {
            ClipboardManager.shared.copyPaths([current])
        }
    }

    @objc func moveToTrash(_ sender: Any?) {
        let urls = activeSelectedURLs()
        guard !urls.isEmpty else { return }
        trash(urls: urls)
    }

    @objc func toggleHiddenFiles(_ sender: Any?) {
        showHiddenFiles.toggle()
        folderTreeVC.showHiddenFiles = showHiddenFiles
        fileListVC.showHiddenFiles = showHiddenFiles
        topBar.updateToggleState(
            foldersFirst: fileListVC.sortOrder.foldersFirst,
            showHiddenFiles: showHiddenFiles
        )
        if let dir = currentDirectory {
            fileListVC.loadDirectory(dir, preservingSelection: true)
        }
    }

    @objc func toggleFoldersFirst(_ sender: Any?) {
        fileListVC.sortOrder.foldersFirst.toggle()
        topBar.updateToggleState(
            foldersFirst: fileListVC.sortOrder.foldersFirst,
            showHiddenFiles: showHiddenFiles
        )
    }

    @objc func toggleCurrentFolderFavorite(_ sender: Any?) {
        guard let dir = currentDirectory else { return }
        toggleFavorite(url: dir)
    }

    private func toggleFavorite(url: URL) {
        favoritesStore.toggle(url)
        folderTreeVC.updateFavorites(favoritesStore.urls)
        if let current = currentDirectory {
            topBar.updateFavoriteState(isFavorite: favoritesStore.contains(current))
        }
    }

    @objc func focusPathBar(_ sender: Any?) {
        topBar.pathBar.beginEditing()
    }

    @objc func focusFilter(_ sender: Any?) {
        topBar.focusFilter()
    }

    @objc func refresh(_ sender: Any?) {
        guard let dir = currentDirectory else { return }
        fileListVC.loadDirectory(dir, preservingSelection: true)
        folderTreeVC.reloadTreePreservingSelection()
    }

    // MARK: - File Operations

    private func createNewFolder(in directory: URL) {
        do {
            let createdURL = try FileOperations.createNewFolder(in: directory)
            if directory.standardizedFileURL != currentDirectory?.standardizedFileURL {
                navigate(to: directory, recordHistory: true, selecting: createdURL, syncTree: true)
            } else {
                fileListVC.loadDirectory(directory, selecting: createdURL, preservingSelection: false)
                folderTreeVC.refreshDirectory(directory)
            }
            fileListVC.focus()
            fileListVC.beginInlineRename(for: createdURL)
        } catch {
            showError(error.localizedDescription)
        }
    }

    private func pasteInto(directory: URL) {
        let urls = ClipboardManager.shared.pasteboardFileURLs()
        guard !urls.isEmpty else { return }

        let isCut = ClipboardManager.shared.isCutOperation
        performTransfer(urls: urls, into: directory, isCopy: !isCut, clearCutOnMove: isCut)
    }

    private func handleDrop(urls: [URL], into destination: URL, isCopy: Bool) {
        performTransfer(urls: urls, into: destination, isCopy: isCopy, clearCutOnMove: false)
    }

    private func performTransfer(urls: [URL], into destination: URL, isCopy: Bool, clearCutOnMove: Bool) {
        do {
            let affectedParents = Set(urls.map { $0.deletingLastPathComponent().standardizedFileURL })
            let resultURLs: [URL]
            if isCopy {
                resultURLs = try FileOperations.copyItems(urls, to: destination)
            } else {
                resultURLs = try FileOperations.moveItems(urls, to: destination)
                if clearCutOnMove {
                    ClipboardManager.shared.clearCutState()
                }
            }

            if let current = currentDirectory {
                let droppedIntoCurrent = destination.standardizedFileURL == current.standardizedFileURL
                fileListVC.loadDirectory(current, selecting: droppedIntoCurrent ? resultURLs.first : nil, preservingSelection: false)
                if droppedIntoCurrent && resultURLs.count > 1 {
                    fileListVC.select(urls: resultURLs)
                }
            }
            folderTreeVC.refreshDirectory(destination)
            for parent in affectedParents {
                folderTreeVC.refreshDirectory(parent)
            }
        } catch {
            showError(error.localizedDescription)
        }
    }

    private func trash(urls: [URL]) {
        do {
            let affectedParents = Set(urls.map { $0.deletingLastPathComponent().standardizedFileURL })
            let trashingCurrent = currentDirectory.map { curr in
                urls.contains { $0.standardizedFileURL == curr.standardizedFileURL }
            } ?? false

            try FileOperations.trashItems(urls)

            if trashingCurrent, let current = currentDirectory, let parent = PathResolver.parentDirectory(of: current) {
                navigate(to: parent, recordHistory: true, syncTree: true)
            } else if let current = currentDirectory {
                fileListVC.loadDirectory(current, preservingSelection: false)
            }

            for parent in affectedParents {
                folderTreeVC.refreshDirectory(parent)
            }
        } catch {
            showError(error.localizedDescription)
        }
    }

    private func promptRenameForFolder(_ url: URL) {
        let alert = NSAlert()
        alert.messageText = "Rename Folder"
        alert.informativeText = "Enter a new name for \"\(url.lastPathComponent)\":"
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.stringValue = url.lastPathComponent
        alert.accessoryView = input
        alert.window.initialFirstResponder = input

        guard let window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let newName = input.stringValue
                do {
                    let renamed = try FileOperations.rename(item: url, to: newName)
                    let parent = url.deletingLastPathComponent().standardizedFileURL
                    self.folderTreeVC.refreshDirectory(parent)
                    if self.currentDirectory?.standardizedFileURL == url.standardizedFileURL {
                        self.navigate(to: renamed, recordHistory: false, syncTree: true)
                    } else if let current = self.currentDirectory {
                        self.fileListVC.loadDirectory(current, selecting: renamed, preservingSelection: false)
                    }
                } catch {
                    self.showError(error.localizedDescription)
                }
            }
        }
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Operation Failed"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    // MARK: - QLPreviewPanelController

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            previewPanel = panel
            panel.dataSource = self
            panel.delegate = self
            previewItems = activeSelectedURLs().map { QuickLookItem(url: $0) }
        }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            if previewPanel === panel {
                previewPanel = nil
            }
            panel.dataSource = nil
            panel.delegate = nil
        }
    }
}

// MARK: - NSWindowDelegate

extension MainWindowController: NSWindowDelegate {
    func windowDidResize(_ notification: Notification) {
        window?.saveFrame(usingName: Self.windowFrameAutosaveName)
    }

    func windowDidMove(_ notification: Notification) {
        window?.saveFrame(usingName: Self.windowFrameAutosaveName)
    }

    func windowWillClose(_ notification: Notification) {
        watcher.stop()
        NotificationCenter.default.removeObserver(self)
        onWillClose?(self)
    }
}

// MARK: - NSSplitViewDelegate

extension MainWindowController: NSSplitViewDelegate {
    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        160
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        max(160, min(540, splitView.bounds.width - 320))
    }

    func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool {
        view === fileListVC.view
    }
}

// MARK: - QLPreviewPanelDataSource & QLPreviewPanelDelegate

extension MainWindowController: QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated {
            previewItems.count
        }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            previewItems[index]
        }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        nonisolated(unsafe) let keyEvent = event
        return MainActor.assumeIsolated {
            if let keyEvent, keyEvent.type == .keyDown {
                if isTreeFocused {
                    folderTreeVC.outlineView.keyDown(with: keyEvent)
                } else {
                    fileListVC.tableView.keyDown(with: keyEvent)
                }
                return true
            }
            return false
        }
    }
}

// MARK: - NSMenuItemValidation

extension MainWindowController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let isEditingText = window?.firstResponder is NSTextView
        let hasSelection = !activeSelectedURLs().isEmpty

        switch menuItem.action {
        case #selector(navigateBack(_:)):
            return history.canGoBack
        case #selector(navigateForward(_:)):
            return history.canGoForward
        case #selector(navigateUp(_:)):
            return currentDirectory.flatMap(PathResolver.parentDirectory(of:)) != nil
        case #selector(toggleHiddenFiles(_:)):
            menuItem.state = showHiddenFiles ? .on : .off
            return true
        case #selector(toggleFoldersFirst(_:)):
            menuItem.state = fileListVC.sortOrder.foldersFirst ? .on : .off
            return true
        case #selector(toggleCurrentFolderFavorite(_:)):
            if let current = currentDirectory {
                let isFav = favoritesStore.contains(current)
                menuItem.title = isFav ? "Remove Current Folder from Favorites" : "Add Current Folder to Favorites"
                return true
            }
            return false
        case #selector(copy(_:)), #selector(cut(_:)), #selector(moveToTrash(_:)), #selector(openSelected(_:)), #selector(toggleQuickLook(_:)):
            return !isEditingText && hasSelection
        case #selector(showInfo(_:)):
            return !isEditingText && (hasSelection || currentDirectory != nil)
        case #selector(renameSelected(_:)):
            return !isEditingText && activeSelectedURLs().count == 1
        case #selector(paste(_:)):
            return !isEditingText && !ClipboardManager.shared.pasteboardFileURLs().isEmpty
        default:
            return true
        }
    }
}

// MARK: - FolderTreeViewControllerDelegate

extension MainWindowController: FolderTreeViewControllerDelegate {
    func folderTree(_ controller: FolderTreeViewController, didSelectFolder url: URL) {
        navigate(to: url, recordHistory: true, syncTree: false)
    }

    func folderTree(_ controller: FolderTreeViewController, didRequestOpenInNewWindow url: URL) {
        onOpenNewWindow?(url)
    }

    func folderTreeDidRequestFocusSwitch(_ controller: FolderTreeViewController) {
        fileListVC.focus()
    }

    func folderTreeDidRequestNavigateUp(_ controller: FolderTreeViewController) {
        navigateUp(nil)
    }

    func folderTreeDidRequestNavigateBack(_ controller: FolderTreeViewController) {
        navigateBack(nil)
    }

    func folderTreeDidRequestNavigateForward(_ controller: FolderTreeViewController) {
        navigateForward(nil)
    }

    func folderTree(_ controller: FolderTreeViewController, didRequestNewFolderIn url: URL) {
        createNewFolder(in: url)
    }

    func folderTree(_ controller: FolderTreeViewController, didRequestRename url: URL) {
        promptRenameForFolder(url)
    }

    func folderTree(_ controller: FolderTreeViewController, didRequestCopy urls: [URL]) {
        ClipboardManager.shared.copy(urls: urls)
        fileListVC.refreshVisualState()
    }

    func folderTree(_ controller: FolderTreeViewController, didRequestCut urls: [URL]) {
        ClipboardManager.shared.cut(urls: urls)
        fileListVC.refreshVisualState()
    }

    func folderTree(_ controller: FolderTreeViewController, didRequestPasteInto url: URL) {
        pasteInto(directory: url)
    }

    func folderTree(_ controller: FolderTreeViewController, didRequestCopyPaths urls: [URL]) {
        ClipboardManager.shared.copyPaths(urls)
    }

    func folderTree(_ controller: FolderTreeViewController, didRequestTrash urls: [URL]) {
        trash(urls: urls)
    }

    func folderTree(_ controller: FolderTreeViewController, didDropURLs urls: [URL], into destination: URL, isCopy: Bool) {
        handleDrop(urls: urls, into: destination, isCopy: isCopy)
    }

    func folderTree(_ controller: FolderTreeViewController, didRequestShowInfo url: URL) {
        openInfoPanel(for: url)
    }

    func folderTreeDidRequestQuickLook(_ controller: FolderTreeViewController) {
        toggleQuickLook(nil)
    }

    func folderTree(_ controller: FolderTreeViewController, isFavorite url: URL) -> Bool {
        favoritesStore.contains(url)
    }

    func folderTree(_ controller: FolderTreeViewController, didRequestToggleFavorite url: URL) {
        toggleFavorite(url: url)
    }

    func folderTree(_ controller: FolderTreeViewController, didDropFavorites urls: [URL], at index: Int?) {
        var insertAt = index
        for url in urls {
            if favoritesStore.contains(url) {
                if let targetIndex = insertAt {
                    favoritesStore.move(url, to: targetIndex)
                }
            } else {
                favoritesStore.add(url, at: insertAt)
                if let idx = insertAt {
                    insertAt = idx + 1
                }
            }
        }
        folderTreeVC.updateFavorites(favoritesStore.urls)
        if let current = currentDirectory {
            topBar.updateFavoriteState(isFavorite: favoritesStore.contains(current))
        }
    }
}

// MARK: - FileListViewControllerDelegate

extension MainWindowController: FileListViewControllerDelegate {
    func fileList(_ controller: FileListViewController, didOpenItems items: [FileItem]) {
        guard !items.isEmpty else { return }
        if items.count == 1, let first = items.first, first.isBrowsableFolder {
            navigate(to: first.url, recordHistory: true, syncTree: true)
            fileListVC.focus()
            return
        }

        for item in items {
            if item.isBrowsableFolder {
                navigate(to: item.url, recordHistory: true, syncTree: true)
                return
            } else {
                NSWorkspace.shared.open(item.url)
            }
        }
    }

    func fileListDidRequestFocusSwitch(_ controller: FileListViewController) {
        folderTreeVC.focus()
    }

    func fileListDidRequestNavigateUp(_ controller: FileListViewController) {
        navigateUp(nil)
    }

    func fileListDidRequestNavigateBack(_ controller: FileListViewController) {
        navigateBack(nil)
    }

    func fileListDidRequestNavigateForward(_ controller: FileListViewController) {
        navigateForward(nil)
    }

    func fileListDidRequestNewFolder(_ controller: FileListViewController) {
        guard let dir = currentDirectory else { return }
        createNewFolder(in: dir)
    }

    func fileList(_ controller: FileListViewController, didRenameItem item: FileItem, to newName: String) {
        do {
            let renamed = try FileOperations.rename(item: item.url, to: newName)
            if let dir = currentDirectory {
                fileListVC.loadDirectory(dir, selecting: renamed, preservingSelection: false)
                folderTreeVC.refreshDirectory(dir)
            }
        } catch {
            showError(error.localizedDescription)
            if let dir = currentDirectory {
                fileListVC.loadDirectory(dir, preservingSelection: true)
            }
        }
    }

    func fileList(_ controller: FileListViewController, didRequestCopy items: [FileItem]) {
        ClipboardManager.shared.copy(urls: items.map(\.url))
        fileListVC.refreshVisualState()
    }

    func fileList(_ controller: FileListViewController, didRequestCut items: [FileItem]) {
        ClipboardManager.shared.cut(urls: items.map(\.url))
        fileListVC.refreshVisualState()
    }

    func fileListDidRequestPaste(_ controller: FileListViewController) {
        guard let dir = currentDirectory else { return }
        pasteInto(directory: dir)
    }

    func fileList(_ controller: FileListViewController, didRequestCopyPaths items: [FileItem]) {
        ClipboardManager.shared.copyPaths(items.map(\.url))
    }

    func fileList(_ controller: FileListViewController, didRequestTrash items: [FileItem]) {
        trash(urls: items.map(\.url))
    }

    func fileList(_ controller: FileListViewController, didDropURLs urls: [URL], into destination: URL, isCopy: Bool) {
        handleDrop(urls: urls, into: destination, isCopy: isCopy)
    }

    func fileListDidRequestQuickLook(_ controller: FileListViewController) {
        toggleQuickLook(nil)
    }

    func fileList(_ controller: FileListViewController, didRequestShowInfo items: [FileItem]) {
        guard let first = items.first else { return }
        openInfoPanel(for: first.url)
    }

    func fileListSelectionDidChange(_ controller: FileListViewController) {
        refreshQuickLookIfVisible()
    }

    func fileList(_ controller: FileListViewController, isFavorite url: URL) -> Bool {
        favoritesStore.contains(url)
    }

    func fileList(_ controller: FileListViewController, didRequestToggleFavorite url: URL) {
        toggleFavorite(url: url)
    }

    func fileList(_ controller: FileListViewController, didRequestOpenInNewWindow url: URL) {
        onOpenNewWindow?(url)
    }
}
