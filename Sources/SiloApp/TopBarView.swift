import AppKit

@MainActor
final class TopBarView: NSView {
    var onBack: (() -> Void)?
    var onForward: (() -> Void)?
    var onUp: (() -> Void)?
    var onNavigateToURL: ((URL) -> Void)?
    var onSubmitPathString: ((String) -> Void)?
    var onFilterChanged: ((String) -> Void)?
    var onFilterCancelled: (() -> Void)?
    var onToggleFoldersFirst: (() -> Void)?
    var onToggleHiddenFiles: (() -> Void)?
    var onToggleFavorite: (() -> Void)?

    private let backButton = NSButton()
    private let forwardButton = NSButton()
    private let upButton = NSButton()
    let pathBar = PathBarView()
    let filterField = NSSearchField()
    private let favoriteButton = NSButton()
    private let foldersFirstButton = NSButton()
    private let hiddenFilesButton = NSButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        translatesAutoresizingMaskIntoConstraints = false

        configureNavButton(backButton, symbol: "chevron.left", tooltip: "Back (⌘[)", action: #selector(backClicked))
        configureNavButton(forwardButton, symbol: "chevron.right", tooltip: "Forward (⌘])", action: #selector(forwardClicked))
        configureNavButton(upButton, symbol: "chevron.up", tooltip: "Enclosing Folder (⌘↑)", action: #selector(upClicked))

        pathBar.translatesAutoresizingMaskIntoConstraints = false
        pathBar.onNavigateToURL = { [weak self] url in self?.onNavigateToURL?(url) }
        pathBar.onSubmitPathString = { [weak self] text in self?.onSubmitPathString?(text) }
        pathBar.onCancelEditing = { [weak self] in self?.onFilterCancelled?() }

        filterField.placeholderString = "Filter (⌘F)"
        filterField.controlSize = .regular
        filterField.delegate = self
        filterField.translatesAutoresizingMaskIntoConstraints = false

        configureToggleButton(
            favoriteButton,
            symbol: "star",
            tooltip: "Add/Remove Current Folder in Favorites (⌘D)",
            action: #selector(favoriteClicked)
        )
        configureToggleButton(
            foldersFirstButton,
            symbol: "folder",
            tooltip: "Folders First",
            action: #selector(foldersFirstClicked)
        )
        configureToggleButton(
            hiddenFilesButton,
            symbol: "eye.slash",
            tooltip: "Toggle Hidden Files (⌘⇧.)",
            action: #selector(hiddenFilesClicked)
        )

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        addSubview(backButton)
        addSubview(forwardButton)
        addSubview(upButton)
        addSubview(pathBar)
        addSubview(filterField)
        addSubview(favoriteButton)
        addSubview(foldersFirstButton)
        addSubview(hiddenFilesButton)
        addSubview(separator)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 42),

            backButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            backButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 28),
            backButton.heightAnchor.constraint(equalToConstant: 26),

            forwardButton.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 2),
            forwardButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            forwardButton.widthAnchor.constraint(equalToConstant: 28),
            forwardButton.heightAnchor.constraint(equalToConstant: 26),

            upButton.leadingAnchor.constraint(equalTo: forwardButton.trailingAnchor, constant: 6),
            upButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            upButton.widthAnchor.constraint(equalToConstant: 28),
            upButton.heightAnchor.constraint(equalToConstant: 26),

            pathBar.leadingAnchor.constraint(equalTo: upButton.trailingAnchor, constant: 10),
            pathBar.centerYAnchor.constraint(equalTo: centerYAnchor),
            pathBar.heightAnchor.constraint(equalToConstant: 26),
            pathBar.trailingAnchor.constraint(equalTo: filterField.leadingAnchor, constant: -10),

            filterField.trailingAnchor.constraint(equalTo: favoriteButton.leadingAnchor, constant: -8),
            filterField.centerYAnchor.constraint(equalTo: centerYAnchor),
            filterField.widthAnchor.constraint(equalToConstant: 190),

            favoriteButton.trailingAnchor.constraint(equalTo: foldersFirstButton.leadingAnchor, constant: -4),
            favoriteButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            favoriteButton.widthAnchor.constraint(equalToConstant: 28),
            favoriteButton.heightAnchor.constraint(equalToConstant: 26),

            foldersFirstButton.trailingAnchor.constraint(equalTo: hiddenFilesButton.leadingAnchor, constant: -4),
            foldersFirstButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            foldersFirstButton.widthAnchor.constraint(equalToConstant: 28),
            foldersFirstButton.heightAnchor.constraint(equalToConstant: 26),

            hiddenFilesButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            hiddenFilesButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            hiddenFilesButton.widthAnchor.constraint(equalToConstant: 28),
            hiddenFilesButton.heightAnchor.constraint(equalToConstant: 26),

            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    private func configureNavButton(_ button: NSButton, symbol: String, tooltip: String, action: Selector) {
        button.bezelStyle = .texturedRounded
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        button.toolTip = tooltip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    private func configureToggleButton(_ button: NSButton, symbol: String, tooltip: String, action: Selector) {
        button.bezelStyle = .texturedRounded
        button.setButtonType(.pushOnPushOff)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
        button.toolTip = tooltip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    func updateNavigationState(canGoBack: Bool, canGoForward: Bool, canGoUp: Bool, currentURL: URL) {
        backButton.isEnabled = canGoBack
        forwardButton.isEnabled = canGoForward
        upButton.isEnabled = canGoUp
        pathBar.setURL(currentURL)
    }

    func updateToggleState(foldersFirst: Bool, showHiddenFiles: Bool) {
        foldersFirstButton.state = foldersFirst ? .on : .off
        hiddenFilesButton.state = showHiddenFiles ? .on : .off
        hiddenFilesButton.image = NSImage(
            systemSymbolName: showHiddenFiles ? "eye" : "eye.slash",
            accessibilityDescription: "Toggle Hidden Files"
        )
    }

    func updateFavoriteState(isFavorite: Bool) {
        favoriteButton.state = isFavorite ? .on : .off
        favoriteButton.image = NSImage(
            systemSymbolName: isFavorite ? "star.fill" : "star",
            accessibilityDescription: isFavorite ? "Remove from Favorites" : "Add to Favorites"
        )
        favoriteButton.contentTintColor = isFavorite ? .systemYellow : nil
        favoriteButton.toolTip = isFavorite ? "Remove Current Folder from Favorites (⌘D)" : "Add Current Folder to Favorites (⌘D)"
    }

    func clearFilter() {
        if !filterField.stringValue.isEmpty {
            filterField.stringValue = ""
            onFilterChanged?("")
        }
    }

    func focusFilter() {
        window?.makeFirstResponder(filterField)
    }

    @objc private func backClicked() { onBack?() }
    @objc private func forwardClicked() { onForward?() }
    @objc private func upClicked() { onUp?() }
    @objc private func foldersFirstClicked() { onToggleFoldersFirst?() }
    @objc private func hiddenFilesClicked() { onToggleHiddenFiles?() }
    @objc private func favoriteClicked() { onToggleFavorite?() }
}

extension TopBarView: NSSearchFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        onFilterChanged?(filterField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            if !filterField.stringValue.isEmpty {
                filterField.stringValue = ""
                onFilterChanged?("")
            }
            onFilterCancelled?()
            return true
        }
        return false
    }
}
