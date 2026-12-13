import AppKit
import Foundation

@MainActor
final class PathBarView: NSView {
    var onNavigateToURL: ((URL) -> Void)?
    var onSubmitPathString: ((String) -> Void)?
    var onCancelEditing: (() -> Void)?

    private let pathControl = NSPathControl()
    private let editField = NSTextField()
    private let editButton = NSButton()
    private var currentURL: URL?
    private var isEditingPath = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor

        pathControl.pathStyle = .standard
        pathControl.focusRingType = .none
        pathControl.backgroundColor = .clear
        pathControl.target = self
        pathControl.action = #selector(pathControlClicked(_:))
        pathControl.translatesAutoresizingMaskIntoConstraints = false

        editButton.bezelStyle = .inline
        editButton.isBordered = false
        editButton.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: "Edit Path")
        editButton.toolTip = "Edit Path (⌘L)"
        editButton.target = self
        editButton.action = #selector(editButtonClicked(_:))
        editButton.translatesAutoresizingMaskIntoConstraints = false

        editField.isHidden = true
        editField.isBordered = false
        editField.drawsBackground = false
        editField.focusRingType = .none
        editField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        editField.placeholderString = "Enter path (e.g. ~/Downloads)..."
        editField.delegate = self
        editField.translatesAutoresizingMaskIntoConstraints = false

        addSubview(pathControl)
        addSubview(editButton)
        addSubview(editField)

        NSLayoutConstraint.activate([
            pathControl.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            pathControl.trailingAnchor.constraint(equalTo: editButton.leadingAnchor, constant: -4),
            pathControl.centerYAnchor.constraint(equalTo: centerYAnchor),

            editButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            editButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            editButton.widthAnchor.constraint(equalToConstant: 20),
            editButton.heightAnchor.constraint(equalToConstant: 20),

            editField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            editField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            editField.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    override func updateLayer() {
        super.updateLayer()
        layer?.borderColor = (isEditingPath ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
    }

    func setURL(_ url: URL) {
        currentURL = url.standardizedFileURL
        pathControl.url = url.standardizedFileURL
        if !isEditingPath {
            editField.stringValue = displayPath(for: url)
        }
    }

    func beginEditing() {
        isEditingPath = true
        pathControl.isHidden = true
        editButton.isHidden = true
        editField.isHidden = false
        if let currentURL {
            editField.stringValue = displayPath(for: currentURL)
        }
        needsDisplay = true
        window?.makeFirstResponder(editField)
        editField.currentEditor()?.selectAll(nil)
    }

    func endEditing(notifyCancel: Bool = false) {
        guard isEditingPath else { return }
        isEditingPath = false
        editField.isHidden = true
        pathControl.isHidden = false
        editButton.isHidden = false
        needsDisplay = true
        if notifyCancel {
            onCancelEditing?()
        }
    }

    private func displayPath(for url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }

    @objc private func pathControlClicked(_ sender: NSPathControl) {
        guard let clickedURL = sender.clickedPathItem?.url else {
            beginEditing()
            return
        }
        onNavigateToURL?(clickedURL.standardizedFileURL)
    }

    @objc private func editButtonClicked(_ sender: Any?) {
        beginEditing()
    }
}

extension PathBarView: NSTextFieldDelegate {
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let input = editField.stringValue
            endEditing(notifyCancel: false)
            onSubmitPathString?(input)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            endEditing(notifyCancel: true)
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if isEditingPath {
            endEditing(notifyCancel: false)
        }
    }
}
