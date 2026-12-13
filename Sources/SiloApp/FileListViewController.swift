import AppKit
import SiloCore

@MainActor
protocol FileListViewControllerDelegate: AnyObject {
    func fileList(_ controller: FileListViewController, didOpenItems items: [FileItem])
    func fileListDidRequestFocusSwitch(_ controller: FileListViewController)
    func fileListDidRequestNavigateUp(_ controller: FileListViewController)
    func fileListDidRequestNavigateBack(_ controller: FileListViewController)
    func fileListDidRequestNavigateForward(_ controller: FileListViewController)
    func fileListDidRequestNewFolder(_ controller: FileListViewController)
    func fileList(_ controller: FileListViewController, didRenameItem item: FileItem, to newName: String)
    func fileList(_ controller: FileListViewController, didRequestCopy items: [FileItem])
    func fileList(_ controller: FileListViewController, didRequestCut items: [FileItem])
    func fileListDidRequestPaste(_ controller: FileListViewController)
    func fileList(_ controller: FileListViewController, didRequestCopyPaths items: [FileItem])
    func fileList(_ controller: FileListViewController, didRequestTrash items: [FileItem])
    func fileList(_ controller: FileListViewController, didDropURLs urls: [URL], into destination: URL, isCopy: Bool)
    func fileListDidRequestQuickLook(_ controller: FileListViewController)
    func fileList(_ controller: FileListViewController, didRequestShowInfo items: [FileItem])
    func fileListSelectionDidChange(_ controller: FileListViewController)
    func fileList(_ controller: FileListViewController, isFavorite url: URL) -> Bool
    func fileList(_ controller: FileListViewController, didRequestToggleFavorite url: URL)
    func fileList(_ controller: FileListViewController, didRequestOpenInNewWindow url: URL)
}

final class SiloTableView: NSTableView {
    var onOpenSelected: (() -> Void)?
    var onFocusSwitch: (() -> Void)?
    var onNavigateUp: (() -> Void)?
    var onNavigateBack: (() -> Void)?
    var onNavigateForward: (() -> Void)?
    var onRename: (() -> Void)?
    var onTrash: (() -> Void)?
    var onQuickLook: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Space -> Quick Look preview
        if event.keyCode == 49 && flags.isEmpty {
            onQuickLook?()
            return
        }

        // Tab / Shift+Tab switches focus to left tree
        if event.keyCode == 48 && (flags.isEmpty || flags == .shift) {
            onFocusSwitch?()
            return
        }

        // Return / Enter -> Open selected item(s)
        if (event.keyCode == 36 || event.keyCode == 76) && flags.isEmpty {
            onOpenSelected?()
            return
        }

        // F2 -> Inline Rename
        if event.keyCode == 120 && flags.isEmpty {
            onRename?()
            return
        }

        // Cmd + Down / Cmd + O -> Open selected item(s)
        if flags == .command && (event.keyCode == 125 || event.charactersIgnoringModifiers?.lowercased() == "o") {
            onOpenSelected?()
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

        // Cmd + Backspace -> Move to Trash
        if event.keyCode == 51 && flags == .command {
            onTrash?()
            return
        }

        super.keyDown(with: event)
    }
}

@MainActor
final class FileListViewController: NSViewController {
    weak var delegate: FileListViewControllerDelegate?

    private enum ColumnID {
        static let name = NSUserInterfaceItemIdentifier("name")
        static let size = NSUserInterfaceItemIdentifier("size")
        static let dateModified = NSUserInterfaceItemIdentifier("dateModified")
        static let kind = NSUserInterfaceItemIdentifier("kind")
    }

    private let scrollView = NSScrollView()
    let tableView = SiloTableView()
    private let statusBar = NSView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: "")

    private var allItems: [FileItem] = []
    private(set) var displayedItems: [FileItem] = []
    private(set) var currentDirectory: URL?
    private var editingItem: FileItem?

    var sortOrder = FileSortOrder(key: .name, ascending: true, foldersFirst: true) {
        didSet {
            applyFilterAndSort(preservingSelection: true)
            updateSortIndicator()
        }
    }

    var filterQuery: String = "" {
        didSet {
            if oldValue != filterQuery {
                applyFilterAndSort(preservingSelection: true)
            }
        }
    }

    var showHiddenFiles: Bool = false

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 600))
        self.view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupTableView()
        setupStatusBar()
        setupEmptyLabel()
        updateSortIndicator()
    }

    private func setupTableView() {
        let nameCol = NSTableColumn(identifier: ColumnID.name)
        nameCol.title = "Name"
        nameCol.width = 320
        nameCol.minWidth = 140
        nameCol.resizingMask = [.autoresizingMask, .userResizingMask]

        let sizeCol = NSTableColumn(identifier: ColumnID.size)
        sizeCol.title = "Size"
        sizeCol.width = 95
        sizeCol.minWidth = 65
        sizeCol.headerCell.alignment = .right
        sizeCol.resizingMask = .userResizingMask

        let dateCol = NSTableColumn(identifier: ColumnID.dateModified)
        dateCol.title = "Date Modified"
        dateCol.width = 165
        dateCol.minWidth = 110
        dateCol.resizingMask = .userResizingMask

        let kindCol = NSTableColumn(identifier: ColumnID.kind)
        kindCol.title = "Kind"
        kindCol.width = 140
        kindCol.minWidth = 80
        kindCol.resizingMask = .userResizingMask

        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(sizeCol)
        tableView.addTableColumn(dateCol)
        tableView.addTableColumn(kindCol)

        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true
        tableView.allowsColumnReordering = true
        tableView.allowsColumnResizing = true
        tableView.rowHeight = 22
        tableView.intercellSpacing = NSSize(width: 8, height: 2)
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.registerForDraggedTypes([.fileURL])
        tableView.setDraggingSourceOperationMask([.move, .copy], forLocal: true)
        tableView.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        tableView.draggingDestinationFeedbackStyle = .regular
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(handleDoubleClick(_:))

        tableView.onOpenSelected = { [weak self] in
            self?.openSelectedItems()
        }
        tableView.onFocusSwitch = { [weak self] in
            guard let self else { return }
            self.delegate?.fileListDidRequestFocusSwitch(self)
        }
        tableView.onNavigateUp = { [weak self] in
            guard let self else { return }
            self.delegate?.fileListDidRequestNavigateUp(self)
        }
        tableView.onNavigateBack = { [weak self] in
            guard let self else { return }
            self.delegate?.fileListDidRequestNavigateBack(self)
        }
        tableView.onNavigateForward = { [weak self] in
            guard let self else { return }
            self.delegate?.fileListDidRequestNavigateForward(self)
        }
        tableView.onRename = { [weak self] in
            self?.beginInlineRenameForSelectedItem()
        }
        tableView.onTrash = { [weak self] in
            guard let self else { return }
            let items = self.selectedItems
            if !items.isEmpty {
                self.delegate?.fileList(self, didRequestTrash: items)
            }
        }
        tableView.onQuickLook = { [weak self] in
            guard let self else { return }
            self.delegate?.fileListDidRequestQuickLook(self)
        }

        let menu = NSMenu()
        menu.delegate = self
        tableView.menu = menu

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(scrollView)
    }

    private func setupStatusBar() {
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        statusBar.wantsLayer = true

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        statusBar.addSubview(separator)
        statusBar.addSubview(statusLabel)
        view.addSubview(statusBar)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: statusBar.topAnchor),

            statusBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 24),

            separator.topAnchor.constraint(equalTo: statusBar.topAnchor),
            separator.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor),

            statusLabel.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 10),
            statusLabel.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -10),
            statusLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor)
        ])
    }

    private func setupEmptyLabel() {
        emptyLabel.font = .systemFont(ofSize: 14)
        emptyLabel.textColor = .tertiaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor)
        ])
    }

    var selectedItems: [FileItem] {
        tableView.selectedRowIndexes.compactMap { row in
            guard row >= 0, row < displayedItems.count else { return nil }
            return displayedItems[row]
        }
    }

    func focus() {
        view.window?.makeFirstResponder(tableView)
        if tableView.selectedRow == -1 && !displayedItems.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }

    func loadDirectory(_ directory: URL, selecting targetURL: URL? = nil, preservingSelection: Bool = false) {
        let previousSelection: Set<URL> = preservingSelection
            ? Set(selectedItems.map(\.url.standardizedFileURL))
            : []

        currentDirectory = directory.standardizedFileURL

        do {
            allItems = try DirectoryLoader.loadItems(in: directory, showHiddenFiles: showHiddenFiles)
            applyFilterAndSort(preservingSelection: false)

            if let targetURL {
                select(urls: [targetURL])
            } else if preservingSelection && !previousSelection.isEmpty {
                select(urls: Array(previousSelection))
            } else if !displayedItems.isEmpty {
                tableView.scrollRowToVisible(0)
            }
            updateStatusBar()
        } catch {
            allItems = []
            displayedItems = []
            tableView.reloadData()
            emptyLabel.stringValue = "Cannot read folder: \(error.localizedDescription)"
            emptyLabel.isHidden = false
            updateStatusBar()
        }
    }

    func refreshVisualState() {
        tableView.reloadData()
        updateStatusBar()
    }

    func select(urls: [URL]) {
        let targetSet = Set(urls.map(\.standardizedFileURL))
        var indexes = IndexSet()
        for (idx, item) in displayedItems.enumerated() {
            if targetSet.contains(item.url.standardizedFileURL) {
                indexes.insert(idx)
            }
        }
        tableView.selectRowIndexes(indexes, byExtendingSelection: false)
        if let first = indexes.first {
            tableView.scrollRowToVisible(first)
        }
        updateStatusBar()
    }

    func beginInlineRenameForSelectedItem() {
        let row = tableView.selectedRow
        guard row >= 0, row < displayedItems.count else { return }
        beginInlineRename(at: row)
    }

    func beginInlineRename(for url: URL) {
        let std = url.standardizedFileURL
        guard let row = displayedItems.firstIndex(where: { $0.url.standardizedFileURL == std }) else {
            return
        }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
        beginInlineRename(at: row)
    }

    private func beginInlineRename(at row: Int) {
        guard row >= 0, row < displayedItems.count else { return }
        let item = displayedItems[row]
        editingItem = item

        let nameColIdx = tableView.column(withIdentifier: ColumnID.name)
        guard nameColIdx >= 0,
              let cell = tableView.view(atColumn: nameColIdx, row: row, makeIfNecessary: true) as? NSTableCellView,
              let textField = cell.textField else {
            return
        }

        textField.isEditable = true
        textField.delegate = self
        view.window?.makeFirstResponder(textField)

        // Select filename stem without extension (Finder-style)
        if let editor = textField.currentEditor() {
            let name = item.name as NSString
            if !item.isBrowsableFolder, !name.pathExtension.isEmpty {
                let stemLength = (name.deletingPathExtension as NSString).length
                editor.selectedRange = NSRange(location: 0, length: stemLength)
            } else {
                editor.selectAll(nil)
            }
        }
    }

    private func applyFilterAndSort(preservingSelection: Bool) {
        let prevSelected = preservingSelection ? Set(selectedItems.map(\.url.standardizedFileURL)) : []
        displayedItems = allItems
            .filtered(by: filterQuery)
            .sorted(by: sortOrder)
        tableView.reloadData()

        if displayedItems.isEmpty {
            emptyLabel.stringValue = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "This folder is empty"
                : "No matching items"
            emptyLabel.isHidden = false
        } else {
            emptyLabel.isHidden = true
        }

        if preservingSelection && !prevSelected.isEmpty {
            select(urls: Array(prevSelected))
        }
        updateStatusBar()
    }

    private func updateSortIndicator() {
        for column in tableView.tableColumns {
            tableView.setIndicatorImage(nil, in: column)
        }
        let targetID: NSUserInterfaceItemIdentifier
        switch sortOrder.key {
        case .name: targetID = ColumnID.name
        case .size: targetID = ColumnID.size
        case .dateModified: targetID = ColumnID.dateModified
        case .kind: targetID = ColumnID.kind
        }
        if let col = tableView.tableColumn(withIdentifier: targetID) {
            let imageName = sortOrder.ascending ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator"
            tableView.setIndicatorImage(NSImage(named: imageName), in: col)
            tableView.highlightedTableColumn = col
        }
    }

    private func updateStatusBar() {
        var parts: [String] = []
        let total = displayedItems.count
        if !filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("\(total) of \(allItems.count) items")
        } else {
            parts.append("\(total) \(total == 1 ? "item" : "items")")
        }

        let selected = selectedItems
        if !selected.isEmpty {
            let totalSize = selected.compactMap(\.size).reduce(0, +)
            if totalSize > 0 {
                let formatted = Self.byteFormatter.string(fromByteCount: totalSize)
                parts.append("\(selected.count) selected (\(formatted))")
            } else {
                parts.append("\(selected.count) selected")
            }
        }

        if showHiddenFiles {
            parts.append("Showing hidden files")
        }

        if sortOrder.foldersFirst {
            parts.append("Folders first")
        }

        statusLabel.stringValue = parts.joined(separator: "  •  ")
    }

    @objc private func handleDoubleClick(_ sender: Any?) {
        let clickedRow = tableView.clickedRow
        guard clickedRow >= 0, clickedRow < displayedItems.count else { return }
        delegate?.fileList(self, didOpenItems: [displayedItems[clickedRow]])
    }

    func openSelectedItems() {
        let items = selectedItems
        guard !items.isEmpty else { return }
        delegate?.fileList(self, didOpenItems: items)
    }
}

extension FileListViewController: NSTableViewDataSource {
    func numberOfRows(in tableView: NSTableView) -> Int {
        displayedItems.count
    }

    // MARK: - Drag & Drop

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        guard row >= 0, row < displayedItems.count else { return nil }
        return displayedItems[row].url as NSURL
    }

    func tableView(
        _ tableView: NSTableView,
        validateDrop info: any NSDraggingInfo,
        proposedRow row: Int,
        proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        let urls = extractDraggedFileURLs(from: info)
        let isCopy = NSEvent.modifierFlags.contains(.option)

        // If hovering directly onto a folder row, drop into that folder
        if dropOperation == .on,
           row >= 0,
           row < displayedItems.count,
           displayedItems[row].isBrowsableFolder {
            let targetFolder = displayedItems[row].url
            if FileOperations.canDrop(sources: urls, into: targetFolder, isCopy: isCopy) {
                return isCopy ? .copy : .move
            }
            return []
        }

        // Otherwise drop into the current directory
        guard let currentDir = currentDirectory else { return [] }
        tableView.setDropRow(-1, dropOperation: .on)
        guard FileOperations.canDrop(sources: urls, into: currentDir, isCopy: isCopy) else {
            return []
        }
        return isCopy ? .copy : .move
    }

    func tableView(
        _ tableView: NSTableView,
        acceptDrop info: any NSDraggingInfo,
        row: Int,
        dropOperation: NSTableView.DropOperation
    ) -> Bool {
        let urls = extractDraggedFileURLs(from: info)
        let isCopy = NSEvent.modifierFlags.contains(.option)

        let destination: URL?
        if dropOperation == .on,
           row >= 0,
           row < displayedItems.count,
           displayedItems[row].isBrowsableFolder {
            destination = displayedItems[row].url
        } else {
            destination = currentDirectory
        }

        guard let dest = destination,
              FileOperations.canDrop(sources: urls, into: dest, isCopy: isCopy) else {
            return false
        }

        delegate?.fileList(self, didDropURLs: urls, into: dest, isCopy: isCopy)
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

extension FileListViewController: NSTableViewDelegate {
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let columnID = tableColumn?.identifier, row < displayedItems.count else { return nil }
        let item = displayedItems[row]
        let isCut = ClipboardManager.shared.cutURLs.contains(item.url.standardizedFileURL)
        let alpha: CGFloat = isCut ? 0.45 : (item.isHidden ? 0.6 : 1.0)

        switch columnID {
        case ColumnID.name:
            let cell = tableView.makeView(withIdentifier: ColumnID.name, owner: self) as? NSTableCellView ?? {
                let c = NSTableCellView()
                c.identifier = ColumnID.name

                let iv = NSImageView()
                iv.translatesAutoresizingMaskIntoConstraints = false
                iv.imageScaling = .scaleProportionallyDown

                let tf = NSTextField(labelWithString: "")
                tf.font = .systemFont(ofSize: 13)
                tf.lineBreakMode = .byTruncatingTail
                tf.isEditable = false
                tf.isBezeled = false
                tf.drawsBackground = false
                tf.translatesAutoresizingMaskIntoConstraints = false

                c.addSubview(iv)
                c.addSubview(tf)
                c.imageView = iv
                c.textField = tf

                NSLayoutConstraint.activate([
                    iv.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 4),
                    iv.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                    iv.widthAnchor.constraint(equalToConstant: 16),
                    iv.heightAnchor.constraint(equalToConstant: 16),
                    tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
                    tf.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -4),
                    tf.centerYAnchor.constraint(equalTo: c.centerYAnchor)
                ])
                return c
            }()

            let icon = NSWorkspace.shared.icon(forFile: item.url.path)
            icon.size = NSSize(width: 16, height: 16)
            cell.imageView?.image = icon
            cell.textField?.stringValue = item.name
            cell.textField?.isEditable = false
            cell.alphaValue = alpha
            return cell

        case ColumnID.size:
            let cell = makeTextCell(in: tableView, identifier: ColumnID.size, alignment: .right)
            cell.textField?.stringValue = item.size.map { Self.byteFormatter.string(fromByteCount: $0) } ?? "--"
            cell.textField?.textColor = .secondaryLabelColor
            cell.alphaValue = alpha
            return cell

        case ColumnID.dateModified:
            let cell = makeTextCell(in: tableView, identifier: ColumnID.dateModified, alignment: .left)
            cell.textField?.stringValue = item.modificationDate.map { Self.dateFormatter.string(from: $0) } ?? "--"
            cell.textField?.textColor = .secondaryLabelColor
            cell.alphaValue = alpha
            return cell

        case ColumnID.kind:
            let cell = makeTextCell(in: tableView, identifier: ColumnID.kind, alignment: .left)
            cell.textField?.stringValue = item.kind
            cell.textField?.textColor = .secondaryLabelColor
            cell.alphaValue = alpha
            return cell

        default:
            return nil
        }
    }

    private func makeTextCell(
        in tableView: NSTableView,
        identifier: NSUserInterfaceItemIdentifier,
        alignment: NSTextAlignment
    ) -> NSTableCellView {
        if let existing = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            return existing
        }
        let cell = NSTableCellView()
        cell.identifier = identifier
        let tf = NSTextField(labelWithString: "")
        tf.font = .systemFont(ofSize: 12)
        tf.alignment = alignment
        tf.lineBreakMode = .byTruncatingTail
        tf.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(tf)
        cell.textField = tf
        NSLayoutConstraint.activate([
            tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        let clickedKey: FileSortKey
        switch tableColumn.identifier {
        case ColumnID.name: clickedKey = .name
        case ColumnID.size: clickedKey = .size
        case ColumnID.dateModified: clickedKey = .dateModified
        case ColumnID.kind: clickedKey = .kind
        default: return
        }
        sortOrder.toggleOrSelect(key: clickedKey)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateStatusBar()
        delegate?.fileListSelectionDidChange(self)
    }
}

extension FileListViewController: NSTextFieldDelegate {
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField else { return }
        textField.isEditable = false
        textField.delegate = nil

        guard let item = editingItem else { return }
        editingItem = nil

        let newName = textField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if newName.isEmpty || newName == item.name {
            textField.stringValue = item.name
            view.window?.makeFirstResponder(tableView)
            return
        }

        delegate?.fileList(self, didRenameItem: item, to: newName)
        view.window?.makeFirstResponder(tableView)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if let textField = control as? NSTextField, let item = editingItem {
                editingItem = nil
                textField.stringValue = item.name
                textField.isEditable = false
                textField.delegate = nil
                view.window?.makeFirstResponder(tableView)
                return true
            }
        }
        return false
    }
}

extension FileListViewController: NSMenuDelegate {
    private func itemsForContextMenu() -> [FileItem] {
        let clicked = tableView.clickedRow
        if clicked >= 0 && clicked < displayedItems.count {
            if tableView.selectedRowIndexes.contains(clicked) {
                return selectedItems
            }
            tableView.selectRowIndexes(IndexSet(integer: clicked), byExtendingSelection: false)
            return [displayedItems[clicked]]
        }
        return selectedItems
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let items = itemsForContextMenu()
        let hasSelection = !items.isEmpty

        if hasSelection {
            let openItem = NSMenuItem(title: "Open", action: #selector(contextOpen(_:)), keyEquivalent: "")
            openItem.target = self
            menu.addItem(openItem)

            if items.count == 1, let first = items.first, first.isBrowsableFolder {
                let openInNewWindowItem = NSMenuItem(title: "Open in New Window", action: #selector(contextOpenInNewWindow(_:)), keyEquivalent: "")
                openInNewWindowItem.target = self
                openInNewWindowItem.representedObject = first.url
                menu.addItem(openInNewWindowItem)
            }

            let quickLookItem = NSMenuItem(title: "Quick Look", action: #selector(contextQuickLook(_:)), keyEquivalent: "")
            quickLookItem.target = self
            menu.addItem(quickLookItem)

            let infoItem = NSMenuItem(title: "Get Info", action: #selector(contextGetInfo(_:)), keyEquivalent: "")
            infoItem.target = self
            menu.addItem(infoItem)

            if items.count == 1, let first = items.first, first.isBrowsableFolder {
                let isFav = delegate?.fileList(self, isFavorite: first.url) ?? false
                let favTitle = isFav ? "Remove from Favorites" : "Add to Favorites"
                let favItem = NSMenuItem(title: favTitle, action: #selector(contextToggleFavorite(_:)), keyEquivalent: "")
                favItem.target = self
                favItem.representedObject = first.url
                menu.addItem(favItem)
            }
        }

        let newFolderItem = NSMenuItem(title: "New Folder", action: #selector(contextNewFolder(_:)), keyEquivalent: "")
        newFolderItem.target = self
        menu.addItem(newFolderItem)

        menu.addItem(.separator())

        if items.count == 1 {
            let renameItem = NSMenuItem(title: "Rename", action: #selector(contextRename(_:)), keyEquivalent: "")
            renameItem.target = self
            menu.addItem(renameItem)
        }

        if hasSelection {
            let copyItem = NSMenuItem(title: "Copy", action: #selector(contextCopy(_:)), keyEquivalent: "")
            copyItem.target = self
            menu.addItem(copyItem)

            let cutItem = NSMenuItem(title: "Cut", action: #selector(contextCut(_:)), keyEquivalent: "")
            cutItem.target = self
            menu.addItem(cutItem)
        }

        let pasteItem = NSMenuItem(title: "Paste", action: #selector(contextPaste(_:)), keyEquivalent: "")
        pasteItem.target = self
        pasteItem.isEnabled = !ClipboardManager.shared.pasteboardFileURLs().isEmpty
        menu.addItem(pasteItem)

        if hasSelection {
            let copyPathItem = NSMenuItem(title: "Copy Path", action: #selector(contextCopyPath(_:)), keyEquivalent: "")
            copyPathItem.target = self
            menu.addItem(copyPathItem)

            menu.addItem(.separator())

            let revealItem = NSMenuItem(title: "Reveal in Finder", action: #selector(contextRevealInFinder(_:)), keyEquivalent: "")
            revealItem.target = self
            menu.addItem(revealItem)

            let trashItem = NSMenuItem(title: "Move to Trash", action: #selector(contextTrash(_:)), keyEquivalent: "")
            trashItem.target = self
            menu.addItem(trashItem)
        }
    }

    @objc private func contextOpen(_ sender: Any?) {
        openSelectedItems()
    }

    @objc private func contextOpenInNewWindow(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        delegate?.fileList(self, didRequestOpenInNewWindow: url)
    }

    @objc private func contextQuickLook(_ sender: Any?) {
        delegate?.fileListDidRequestQuickLook(self)
    }

    @objc private func contextGetInfo(_ sender: Any?) {
        delegate?.fileList(self, didRequestShowInfo: selectedItems)
    }

    @objc private func contextToggleFavorite(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        delegate?.fileList(self, didRequestToggleFavorite: url)
    }

    @objc private func contextNewFolder(_ sender: Any?) {
        delegate?.fileListDidRequestNewFolder(self)
    }

    @objc private func contextRename(_ sender: Any?) {
        beginInlineRenameForSelectedItem()
    }

    @objc private func contextCopy(_ sender: Any?) {
        delegate?.fileList(self, didRequestCopy: selectedItems)
    }

    @objc private func contextCut(_ sender: Any?) {
        delegate?.fileList(self, didRequestCut: selectedItems)
    }

    @objc private func contextPaste(_ sender: Any?) {
        delegate?.fileListDidRequestPaste(self)
    }

    @objc private func contextCopyPath(_ sender: Any?) {
        delegate?.fileList(self, didRequestCopyPaths: selectedItems)
    }

    @objc private func contextRevealInFinder(_ sender: Any?) {
        let urls = selectedItems.map(\.url)
        if !urls.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    @objc private func contextTrash(_ sender: Any?) {
        delegate?.fileList(self, didRequestTrash: selectedItems)
    }
}
