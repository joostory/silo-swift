import AppKit
import SiloCore

@MainActor
protocol FolderTreeViewControllerDelegate: AnyObject {
    func folderTree(_ controller: FolderTreeViewController, didSelectFolder url: URL)
    func folderTree(_ controller: FolderTreeViewController, didRequestOpenInNewWindow url: URL)
    func folderTreeDidRequestFocusSwitch(_ controller: FolderTreeViewController)
    func folderTreeDidRequestNavigateUp(_ controller: FolderTreeViewController)
    func folderTreeDidRequestNavigateBack(_ controller: FolderTreeViewController)
    func folderTreeDidRequestNavigateForward(_ controller: FolderTreeViewController)
    func folderTree(_ controller: FolderTreeViewController, didRequestNewFolderIn url: URL)
    func folderTree(_ controller: FolderTreeViewController, didRequestRename url: URL)
    func folderTree(_ controller: FolderTreeViewController, didRequestCopy urls: [URL])
    func folderTree(_ controller: FolderTreeViewController, didRequestCut urls: [URL])
    func folderTree(_ controller: FolderTreeViewController, didRequestPasteInto url: URL)
    func folderTree(_ controller: FolderTreeViewController, didRequestCopyPaths urls: [URL])
    func folderTree(_ controller: FolderTreeViewController, didRequestTrash urls: [URL])
    func folderTree(_ controller: FolderTreeViewController, didDropURLs urls: [URL], into destination: URL, isCopy: Bool)
    func folderTree(_ controller: FolderTreeViewController, didRequestShowInfo url: URL)
    func folderTreeDidRequestQuickLook(_ controller: FolderTreeViewController)
    func folderTree(_ controller: FolderTreeViewController, isFavorite url: URL) -> Bool
    func folderTree(_ controller: FolderTreeViewController, didRequestToggleFavorite url: URL)
    func folderTree(_ controller: FolderTreeViewController, didDropFavorites urls: [URL], at index: Int?)
}

final class SiloOutlineView: NSOutlineView {
    var onFocusSwitch: (() -> Void)?
    var onNavigateUp: (() -> Void)?
    var onNavigateBack: (() -> Void)?
    var onNavigateForward: (() -> Void)?
    var onRename: (() -> Void)?
    var onTrash: (() -> Void)?
    var onQuickLook: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Space -> Quick Look
        if event.keyCode == 49 && flags.isEmpty {
            onQuickLook?()
            return
        }

        // Tab / Shift+Tab switches focus to right panel
        if event.keyCode == 48 && (flags.isEmpty || flags == .shift) {
            onFocusSwitch?()
            return
        }

        // Cmd + Up -> Parent directory
        if event.keyCode == 126 && flags == .command {
            onNavigateUp?()
            return
        }

        // Cmd + [ / Cmd + ] -> Back / Forward
        if flags == .command {
            if event.charactersIgnoringModifiers == "[" {
                onNavigateBack?()
                return
            }
            if event.charactersIgnoringModifiers == "]" {
                onNavigateForward?()
                return
            }
        }

        // Cmd + Backspace -> Trash
        if event.keyCode == 51 && flags == .command {
            onTrash?()
            return
        }

        // F2 -> Rename
        if event.keyCode == 120 && flags.isEmpty {
            onRename?()
            return
        }

        // Left arrow: collapse expanded item, or move to parent if already collapsed/leaf
        if event.keyCode == 123 && flags.isEmpty {
            let row = selectedRow
            if row >= 0, let item = item(atRow: row) {
                if isItemExpanded(item) {
                    collapseItem(item)
                } else if let parent = self.parent(forItem: item) {
                    let parentRow = self.row(forItem: parent)
                    if parentRow >= 0 && !(delegate?.outlineView?(self, isGroupItem: parent) ?? false) {
                        selectRowIndexes(IndexSet(integer: parentRow), byExtendingSelection: false)
                        scrollRowToVisible(parentRow)
                    }
                }
                return
            }
        }

        // Right arrow: expand item, or move into first child if already expanded
        if event.keyCode == 124 && flags.isEmpty {
            let row = selectedRow
            if row >= 0, let item = item(atRow: row) {
                if isExpandable(item) {
                    if !isItemExpanded(item) {
                        expandItem(item)
                    } else if numberOfChildren(ofItem: item) > 0,
                              let firstChild = child(0, ofItem: item) {
                        let childRow = self.row(forItem: firstChild)
                        if childRow >= 0 {
                            selectRowIndexes(IndexSet(integer: childRow), byExtendingSelection: false)
                            scrollRowToVisible(childRow)
                        }
                    }
                }
                return
            }
        }

        super.keyDown(with: event)
    }
}

@MainActor
final class FolderTreeViewController: NSViewController {
    weak var delegate: FolderTreeViewControllerDelegate?

    var showHiddenFiles: Bool = false {
        didSet {
            if oldValue != showHiddenFiles {
                reloadTreePreservingSelection()
            }
        }
    }

    private var roots: [FolderTreeNode] = []
    private var favoriteURLs: [URL] = FavoritesStore.defaultFavorites()
    private let scrollView = NSScrollView()
    let outlineView = SiloOutlineView()
    private var isSyncingSelection = false
    private var lastSyncedURL: URL?

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 600))
        self.view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupOutlineView()
        loadRoots()
    }

    private func setupOutlineView() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("FolderColumn"))
        column.title = "Folders"
        column.resizingMask = .autoresizingMask
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        outlineView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outlineView.headerView = nil
        outlineView.rowSizeStyle = .small
        outlineView.style = .sourceList
        outlineView.floatsGroupRows = false
        outlineView.indentationPerLevel = 14
        outlineView.allowsMultipleSelection = false
        outlineView.allowsEmptySelection = false
        outlineView.registerForDraggedTypes([.fileURL])
        outlineView.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        outlineView.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        outlineView.dataSource = self
        outlineView.delegate = self

        outlineView.onFocusSwitch = { [weak self] in
            guard let self else { return }
            self.delegate?.folderTreeDidRequestFocusSwitch(self)
        }
        outlineView.onNavigateUp = { [weak self] in
            guard let self else { return }
            self.delegate?.folderTreeDidRequestNavigateUp(self)
        }
        outlineView.onNavigateBack = { [weak self] in
            guard let self else { return }
            self.delegate?.folderTreeDidRequestNavigateBack(self)
        }
        outlineView.onNavigateForward = { [weak self] in
            guard let self else { return }
            self.delegate?.folderTreeDidRequestNavigateForward(self)
        }
        outlineView.onRename = { [weak self] in
            guard let self, let url = self.selectedFolderURL else { return }
            self.delegate?.folderTree(self, didRequestRename: url)
        }
        outlineView.onTrash = { [weak self] in
            guard let self, let url = self.selectedFolderURL else { return }
            self.delegate?.folderTree(self, didRequestTrash: [url])
        }
        outlineView.onQuickLook = { [weak self] in
            guard let self else { return }
            self.delegate?.folderTreeDidRequestQuickLook(self)
        }

        let menu = NSMenu()
        menu.delegate = self
        outlineView.menu = menu

        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func loadRoots() {
        roots = FolderTreeNode.buildDefaultRoots(favoriteURLs: favoriteURLs)
        outlineView.reloadData()
        for root in roots {
            outlineView.expandItem(root)
        }
    }

    func updateFavorites(_ urls: [URL]) {
        favoriteURLs = urls
        let target = lastSyncedURL ?? selectedFolderURL
        isSyncingSelection = true
        roots = FolderTreeNode.buildDefaultRoots(favoriteURLs: favoriteURLs)
        outlineView.reloadData()
        for root in roots {
            outlineView.expandItem(root)
        }
        isSyncingSelection = false
        if let target {
            syncSelection(to: target)
        }
    }

    var selectedFolderURL: URL? {
        let row = outlineView.selectedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? FolderTreeNode else {
            return nil
        }
        return node.url
    }

    func focus() {
        view.window?.makeFirstResponder(outlineView)
    }

    func syncSelection(to directoryURL: URL) {
        let target = directoryURL.standardizedFileURL
        lastSyncedURL = target

        guard let chain = FolderTreeNode.resolveNodeChain(
            for: target,
            in: roots,
            showHiddenFiles: showHiddenFiles
        ), let targetNode = chain.last else {
            return
        }

        isSyncingSelection = true
        defer { isSyncingSelection = false }

        // Expand all ancestors in the chain
        for ancestor in chain.dropLast() {
            if !outlineView.isItemExpanded(ancestor) {
                outlineView.expandItem(ancestor)
            }
        }

        let targetRow = outlineView.row(forItem: targetNode)
        if targetRow >= 0 {
            if outlineView.selectedRow != targetRow {
                outlineView.selectRowIndexes(IndexSet(integer: targetRow), byExtendingSelection: false)
            }
            outlineView.scrollRowToVisible(targetRow)
        }
    }

    func refreshDirectory(_ directoryURL: URL) {
        let std = directoryURL.standardizedFileURL
        isSyncingSelection = true
        defer { isSyncingSelection = false }

        for root in roots {
            refreshMatchingNodes(in: root, targetURL: std)
        }
    }

    private func refreshMatchingNodes(in node: FolderTreeNode, targetURL: URL) {
        if node.url?.standardizedFileURL == targetURL {
            node.refreshLoadedChildren(showHiddenFiles: showHiddenFiles)
            outlineView.reloadItem(node, reloadChildren: true)
        }
        if node.isSectionHeader || node.isChildrenLoaded {
            for child in node.children(showHiddenFiles: showHiddenFiles) {
                refreshMatchingNodes(in: child, targetURL: targetURL)
            }
        }
    }

    func reloadTreePreservingSelection() {
        let target = lastSyncedURL ?? selectedFolderURL
        isSyncingSelection = true
        for root in roots {
            root.refreshLoadedChildren(showHiddenFiles: showHiddenFiles)
            invalidateDescendants(of: root)
        }
        outlineView.reloadData()
        for root in roots {
            outlineView.expandItem(root)
        }
        isSyncingSelection = false

        if let target {
            syncSelection(to: target)
        }
    }

    private func invalidateDescendants(of node: FolderTreeNode) {
        guard node.isSectionHeader || node.isChildrenLoaded else { return }
        for child in node.children(showHiddenFiles: showHiddenFiles) {
            child.invalidateChildren()
        }
    }
}

extension FolderTreeViewController: NSOutlineViewDataSource {
    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if item == nil {
            return roots.count
        }
        guard let node = item as? FolderTreeNode else { return 0 }
        return node.children(showHiddenFiles: showHiddenFiles).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if item == nil {
            return roots[index]
        }
        let node = item as! FolderTreeNode
        return node.children(showHiddenFiles: showHiddenFiles)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? FolderTreeNode else { return false }
        return node.isExpandable(showHiddenFiles: showHiddenFiles)
    }

    // MARK: - Drag & Drop

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        guard let node = item as? FolderTreeNode, let url = node.url else { return nil }
        return url as NSURL
    }

    func outlineView(
        _ outlineView: NSOutlineView,
        validateDrop info: any NSDraggingInfo,
        proposedItem item: Any?,
        proposedChildIndex index: Int
    ) -> NSDragOperation {
        guard let node = item as? FolderTreeNode else {
            return []
        }

        let urls = extractDraggedFileURLs(from: info)

        // Dropping folders onto or between items in the "Favorites" section adds/reorders favorites
        if node.isSectionHeader && node.displayName == "Favorites" {
            let folders = urls.filter { url in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
            }
            guard !folders.isEmpty else { return [] }
            let allAlreadyFavorites = folders.allSatisfy { delegate?.folderTree(self, isFavorite: $0) ?? false }
            if allAlreadyFavorites && index != NSOutlineViewDropOnItemIndex {
                return .move
            }
            return .copy
        }

        guard let destURL = node.url else {
            return []
        }
        if index != NSOutlineViewDropOnItemIndex {
            outlineView.setDropItem(item, dropChildIndex: NSOutlineViewDropOnItemIndex)
        }

        let isCopy = NSEvent.modifierFlags.contains(.option)
        guard FileOperations.canDrop(sources: urls, into: destURL, isCopy: isCopy) else {
            return []
        }
        return isCopy ? .copy : .move
    }

    func outlineView(
        _ outlineView: NSOutlineView,
        acceptDrop info: any NSDraggingInfo,
        item: Any?,
        childIndex index: Int
    ) -> Bool {
        guard let node = item as? FolderTreeNode else {
            return false
        }

        let urls = extractDraggedFileURLs(from: info)

        if node.isSectionHeader && node.displayName == "Favorites" {
            let folders = urls.filter { url in
                var isDir: ObjCBool = false
                return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
            }
            guard !folders.isEmpty else { return false }
            let targetIndex: Int? = (index == NSOutlineViewDropOnItemIndex) ? nil : index
            delegate?.folderTree(self, didDropFavorites: folders, at: targetIndex)
            return true
        }

        guard let destURL = node.url else {
            return false
        }
        let isCopy = NSEvent.modifierFlags.contains(.option)
        guard FileOperations.canDrop(sources: urls, into: destURL, isCopy: isCopy) else {
            return false
        }
        delegate?.folderTree(self, didDropURLs: urls, into: destURL, isCopy: isCopy)
        return true
    }

    private func extractDraggedFileURLs(from info: any NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let objects = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] else {
            return []
        }
        return objects.map(\.standardizedFileURL)
    }
}

extension FolderTreeViewController: NSOutlineViewDelegate {
    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        (item as? FolderTreeNode)?.isSectionHeader ?? false
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        guard let node = item as? FolderTreeNode else { return false }
        return !node.isSectionHeader
    }

    func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool {
        guard let node = item as? FolderTreeNode else { return true }
        return !node.isSectionHeader
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? FolderTreeNode else { return nil }

        if node.isSectionHeader {
            let id = NSUserInterfaceItemIdentifier("HeaderCell")
            let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? {
                let c = NSTableCellView()
                c.identifier = id
                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: 11, weight: .semibold)
                tf.textColor = .secondaryLabelColor
                tf.translatesAutoresizingMaskIntoConstraints = false
                c.addSubview(tf)
                c.textField = tf
                NSLayoutConstraint.activate([
                    tf.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 4),
                    tf.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -4),
                    tf.centerYAnchor.constraint(equalTo: c.centerYAnchor)
                ])
                return c
            }()
            cell.textField?.stringValue = node.displayName.uppercased()
            return cell
        }

        let id = NSUserInterfaceItemIdentifier("FolderCell")
        let cell = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? {
            let c = NSTableCellView()
            c.identifier = id

            let iv = NSImageView()
            iv.translatesAutoresizingMaskIntoConstraints = false
            iv.imageScaling = .scaleProportionallyDown

            let tf = NSTextField(labelWithString: "")
            tf.font = .systemFont(ofSize: 13)
            tf.lineBreakMode = .byTruncatingTail
            tf.translatesAutoresizingMaskIntoConstraints = false

            c.addSubview(iv)
            c.addSubview(tf)
            c.imageView = iv
            c.textField = tf

            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 2),
                iv.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 16),
                iv.heightAnchor.constraint(equalToConstant: 16),
                tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                tf.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: c.centerYAnchor)
            ])
            return c
        }()

        cell.textField?.stringValue = node.displayName
        if let url = node.url {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 16, height: 16)
            cell.imageView?.image = icon
            let isHidden = url.lastPathComponent.hasPrefix(".")
            cell.alphaValue = isHidden ? 0.6 : 1.0
        }
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection else { return }
        guard let url = selectedFolderURL else { return }
        lastSyncedURL = url.standardizedFileURL
        delegate?.folderTree(self, didSelectFolder: url)
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard let node = notification.userInfo?["NSObject"] as? FolderTreeNode,
              !node.isSectionHeader,
              node.isChildrenLoaded,
              node.children(showHiddenFiles: showHiddenFiles).isEmpty else {
            return
        }
        // Hide the disclosure triangle once we know this folder has no subdirectories.
        outlineView.reloadItem(node)
    }
}

extension FolderTreeViewController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let clickedRow = outlineView.clickedRow
        let row = clickedRow >= 0 ? clickedRow : outlineView.selectedRow
        guard row >= 0,
              let node = outlineView.item(atRow: row) as? FolderTreeNode,
              let url = node.url else {
            return
        }

        let openItem = NSMenuItem(title: "Open", action: #selector(contextOpen(_:)), keyEquivalent: "")
        openItem.target = self
        openItem.representedObject = url
        menu.addItem(openItem)

        let openInNewWindowItem = NSMenuItem(title: "Open in New Window", action: #selector(contextOpenInNewWindow(_:)), keyEquivalent: "")
        openInNewWindowItem.target = self
        openInNewWindowItem.representedObject = url
        menu.addItem(openInNewWindowItem)

        let isFav = delegate?.folderTree(self, isFavorite: url) ?? false
        let favTitle = isFav ? "Remove from Favorites" : "Add to Favorites"
        let favItem = NSMenuItem(title: favTitle, action: #selector(contextToggleFavorite(_:)), keyEquivalent: "")
        favItem.target = self
        favItem.representedObject = url
        menu.addItem(favItem)

        let newFolderItem = NSMenuItem(title: "New Folder", action: #selector(contextNewFolder(_:)), keyEquivalent: "")
        newFolderItem.target = self
        newFolderItem.representedObject = url
        menu.addItem(newFolderItem)

        menu.addItem(.separator())

        let renameItem = NSMenuItem(title: "Rename…", action: #selector(contextRename(_:)), keyEquivalent: "")
        renameItem.target = self
        renameItem.representedObject = url
        menu.addItem(renameItem)

        let copyItem = NSMenuItem(title: "Copy", action: #selector(contextCopy(_:)), keyEquivalent: "")
        copyItem.target = self
        copyItem.representedObject = url
        menu.addItem(copyItem)

        let cutItem = NSMenuItem(title: "Cut", action: #selector(contextCut(_:)), keyEquivalent: "")
        cutItem.target = self
        cutItem.representedObject = url
        menu.addItem(cutItem)

        let pasteItem = NSMenuItem(title: "Paste Here", action: #selector(contextPaste(_:)), keyEquivalent: "")
        pasteItem.target = self
        pasteItem.representedObject = url
        pasteItem.isEnabled = !ClipboardManager.shared.pasteboardFileURLs().isEmpty
        menu.addItem(pasteItem)

        let copyPathItem = NSMenuItem(title: "Copy Path", action: #selector(contextCopyPath(_:)), keyEquivalent: "")
        copyPathItem.target = self
        copyPathItem.representedObject = url
        menu.addItem(copyPathItem)

        menu.addItem(.separator())

        let revealItem = NSMenuItem(title: "Reveal in Finder", action: #selector(contextRevealInFinder(_:)), keyEquivalent: "")
        revealItem.target = self
        revealItem.representedObject = url
        menu.addItem(revealItem)

        let infoItem = NSMenuItem(title: "Get Info", action: #selector(contextGetInfo(_:)), keyEquivalent: "")
        infoItem.target = self
        infoItem.representedObject = url
        menu.addItem(infoItem)

        let trashItem = NSMenuItem(title: "Move to Trash", action: #selector(contextTrash(_:)), keyEquivalent: "")
        trashItem.target = self
        trashItem.representedObject = url
        menu.addItem(trashItem)
    }

    @objc private func contextOpen(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        delegate?.folderTree(self, didSelectFolder: url)
    }

    @objc private func contextOpenInNewWindow(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        delegate?.folderTree(self, didRequestOpenInNewWindow: url)
    }

    @objc private func contextToggleFavorite(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        delegate?.folderTree(self, didRequestToggleFavorite: url)
    }

    @objc private func contextNewFolder(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        delegate?.folderTree(self, didRequestNewFolderIn: url)
    }

    @objc private func contextRename(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        delegate?.folderTree(self, didRequestRename: url)
    }

    @objc private func contextCopy(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        delegate?.folderTree(self, didRequestCopy: [url])
    }

    @objc private func contextCut(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        delegate?.folderTree(self, didRequestCut: [url])
    }

    @objc private func contextPaste(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        delegate?.folderTree(self, didRequestPasteInto: url)
    }

    @objc private func contextCopyPath(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        delegate?.folderTree(self, didRequestCopyPaths: [url])
    }

    @objc private func contextRevealInFinder(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func contextGetInfo(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        delegate?.folderTree(self, didRequestShowInfo: url)
    }

    @objc private func contextTrash(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        delegate?.folderTree(self, didRequestTrash: [url])
    }
}
