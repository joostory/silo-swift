import AppKit
import Foundation

@MainActor
final class FileInfoPanelController: NSWindowController {
    private let targetURL: URL
    private let sizeValueLabel = NSTextField(labelWithString: "Calculating…")
    private var sizeTask: Task<Void, Never>?

    private static let byteFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.includesActualByteCount = true
        return f
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .long
        f.timeStyle = .medium
        return f
    }()

    init(url: URL) {
        self.targetURL = url.standardizedFileURL

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 340),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "\(url.lastPathComponent) Info"
        panel.isFloatingPanel = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.center()

        super.init(window: panel)
        buildContent()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        sizeTask?.cancel()
    }

    override func cancelOperation(_ sender: Any?) {
        close()
    }

    private func buildContent() {
        guard let contentView = window?.contentView else { return }

        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isPackageKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .creationDateKey,
            .contentModificationDateKey,
            .localizedTypeDescriptionKey
        ]
        let values = try? targetURL.resourceValues(forKeys: keys)
        let attrs = try? FileManager.default.attributesOfItem(atPath: targetURL.path)

        let isDir = values?.isDirectory ?? false
        let isPackage = values?.isPackage ?? false
        let isSymlink = values?.isSymbolicLink ?? false
        let kind = values?.localizedTypeDescription ?? (isDir ? "Folder" : "Document")

        // Header: icon + name + kind
        let iconView = NSImageView()
        let icon = NSWorkspace.shared.icon(forFile: targetURL.path)
        icon.size = NSSize(width: 48, height: 48)
        iconView.image = icon
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let nameLabel = NSTextField(labelWithString: targetURL.lastPathComponent.isEmpty ? "/" : targetURL.lastPathComponent)
        nameLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.isSelectable = true

        let kindSubtitle = NSTextField(labelWithString: kind)
        kindSubtitle.font = .systemFont(ofSize: 12)
        kindSubtitle.textColor = .secondaryLabelColor

        let headerTextStack = NSStackView(views: [nameLabel, kindSubtitle])
        headerTextStack.orientation = .vertical
        headerTextStack.alignment = .leading
        headerTextStack.spacing = 2

        let headerStack = NSStackView(views: [iconView, headerTextStack])
        headerStack.orientation = .horizontal
        headerStack.alignment = .centerY
        headerStack.spacing = 12
        headerStack.translatesAutoresizingMaskIntoConstraints = false

        let topSeparator = NSBox()
        topSeparator.boxType = .separator
        topSeparator.translatesAutoresizingMaskIntoConstraints = false

        // Metadata rows
        let grid = NSGridView()
        grid.rowSpacing = 6
        grid.columnSpacing = 10
        grid.translatesAutoresizingMaskIntoConstraints = false

        func addRow(_ title: String, valueView: NSView) {
            let keyLabel = NSTextField(labelWithString: "\(title):")
            keyLabel.font = .systemFont(ofSize: 12, weight: .medium)
            keyLabel.textColor = .secondaryLabelColor
            keyLabel.alignment = .right
            grid.addRow(with: [keyLabel, valueView])
        }

        func makeValueLabel(_ text: String, selectable: Bool = true) -> NSTextField {
            let tf = NSTextField(wrappingLabelWithString: text)
            tf.font = .systemFont(ofSize: 12)
            tf.isSelectable = selectable
            tf.maximumNumberOfLines = 3
            return tf
        }

        addRow("Kind", valueView: makeValueLabel(kind))

        sizeValueLabel.font = .systemFont(ofSize: 12)
        sizeValueLabel.isSelectable = true
        if isDir && !isPackage {
            sizeValueLabel.stringValue = "Calculating…"
            computeFolderSizeAsync(for: targetURL)
        } else if let fileSize = values?.fileSize {
            sizeValueLabel.stringValue = Self.byteFormatter.string(fromByteCount: Int64(fileSize))
        } else {
            sizeValueLabel.stringValue = "--"
        }
        addRow("Size", valueView: sizeValueLabel)

        let wherePath = targetURL.deletingLastPathComponent().path
        addRow("Where", valueView: makeValueLabel(wherePath))

        let createdText = values?.creationDate.map { Self.dateFormatter.string(from: $0) } ?? "--"
        addRow("Created", valueView: makeValueLabel(createdText))

        let modifiedText = values?.contentModificationDate.map { Self.dateFormatter.string(from: $0) } ?? "--"
        addRow("Modified", valueView: makeValueLabel(modifiedText))

        if let posix = (attrs?[.posixPermissions] as? NSNumber)?.uint16Value {
            let permText = "\(Self.formatPOSIXPermissions(posix)) (\(String(format: "%03o", posix & 0o777)))"
            addRow("Permissions", valueView: makeValueLabel(permText))
        }

        if let owner = attrs?[.ownerAccountName] as? String {
            let group = attrs?[.groupOwnerAccountName] as? String ?? ""
            let ownerText = group.isEmpty ? owner : "\(owner) : \(group)"
            addRow("Owner", valueView: makeValueLabel(ownerText))
        }

        if isSymlink, let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: targetURL.path) {
            addRow("Target", valueView: makeValueLabel(dest))
        }

        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 0).width = 86
        grid.column(at: 1).xPlacement = .fill

        let bottomSeparator = NSBox()
        bottomSeparator.boxType = .separator
        bottomSeparator.translatesAutoresizingMaskIntoConstraints = false

        let copyPathBtn = NSButton(title: "Copy Path", target: self, action: #selector(copyPathClicked))
        copyPathBtn.bezelStyle = .rounded

        let revealBtn = NSButton(title: "Reveal in Finder", target: self, action: #selector(revealClicked))
        revealBtn.bezelStyle = .rounded

        let buttonStack = NSStackView(views: [copyPathBtn, revealBtn])
        buttonStack.orientation = .horizontal
        buttonStack.spacing = 8
        buttonStack.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(headerStack)
        contentView.addSubview(topSeparator)
        contentView.addSubview(grid)
        contentView.addSubview(bottomSeparator)
        contentView.addSubview(buttonStack)

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 48),
            iconView.heightAnchor.constraint(equalToConstant: 48),

            headerStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            headerStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            headerStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            topSeparator.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 12),
            topSeparator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            topSeparator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            grid.topAnchor.constraint(equalTo: topSeparator.bottomAnchor, constant: 12),
            grid.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            grid.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            bottomSeparator.topAnchor.constraint(greaterThanOrEqualTo: grid.bottomAnchor, constant: 14),
            bottomSeparator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            bottomSeparator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            buttonStack.topAnchor.constraint(equalTo: bottomSeparator.bottomAnchor, constant: 10),
            buttonStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            buttonStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12)
        ])
    }

    private func computeFolderSizeAsync(for url: URL) {
        sizeTask?.cancel()
        sizeTask = Task.detached(priority: .utility) {
            let (totalBytes, itemCount) = Self.calculateFolderSize(at: url)
            if Task.isCancelled { return }
            await MainActor.run { [weak self] in
                guard let self else { return }
                let formatted = Self.byteFormatter.string(fromByteCount: totalBytes)
                self.sizeValueLabel.stringValue = "\(formatted) (\(itemCount) \(itemCount == 1 ? "item" : "items"))"
            }
        }
    }

    nonisolated private static func calculateFolderSize(at url: URL) -> (Int64, Int) {
        var totalBytes: Int64 = 0
        var itemCount = 0

        if let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: []
        ) {
            for case let fileURL as URL in enumerator {
                if Task.isCancelled { return (totalBytes, itemCount) }
                itemCount += 1
                if let vals = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                   vals.isRegularFile == true,
                   let size = vals.fileSize {
                    totalBytes += Int64(size)
                }
            }
        }
        return (totalBytes, itemCount)
    }

    private static func formatPOSIXPermissions(_ mode: UInt16) -> String {
        let flags: [(UInt16, Character)] = [
            (0o400, "r"), (0o200, "w"), (0o100, "x"),
            (0o040, "r"), (0o020, "w"), (0o010, "x"),
            (0o004, "r"), (0o002, "w"), (0o001, "x")
        ]
        return String(flags.map { (mode & $0.0) != 0 ? $0.1 : "-" })
    }

    @objc private func copyPathClicked() {
        ClipboardManager.shared.copyPaths([targetURL])
    }

    @objc private func revealClicked() {
        NSWorkspace.shared.activateFileViewerSelecting([targetURL])
    }
}
