import AppKit
import SiloCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowControllers: [MainWindowController] = []
    private let favoritesStore = FavoritesStore()
    private let initialTarget: ResolvedTarget

    init(initialTarget: ResolvedTarget) {
        self.initialTarget = initialTarget
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        openWindow(target: initialTarget)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
            openWindow(target: ResolvedTarget(directory: home, selectedFile: nil))
        }
        return true
    }

    @objc func newWindow(_ sender: Any?) {
        let activeController = activeWindowController()
        let directory = activeController?.currentDirectory
            ?? FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        openWindow(
            target: ResolvedTarget(directory: directory, selectedFile: nil),
            cascadingFrom: activeController?.window
        )
    }

    @discardableResult
    func openWindow(target: ResolvedTarget, cascadingFrom referenceWindow: NSWindow? = nil) -> MainWindowController {
        let controller = MainWindowController(
            initialTarget: target,
            favoritesStore: favoritesStore,
            cascadingFrom: referenceWindow
        )
        controller.onOpenNewWindow = { [weak self, weak controller] url in
            self?.openWindow(
                target: ResolvedTarget(directory: url, selectedFile: nil),
                cascadingFrom: controller?.window
            )
        }
        controller.onWillClose = { [weak self] closedController in
            self?.windowControllers.removeAll { $0 === closedController }
        }
        windowControllers.append(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        return controller
    }

    private func activeWindowController() -> MainWindowController? {
        if let keyWindow = NSApp.keyWindow,
           let match = windowControllers.first(where: { $0.window === keyWindow }) {
            return match
        }
        if let mainWindow = NSApp.mainWindow,
           let match = windowControllers.first(where: { $0.window === mainWindow }) {
            return match
        }
        return windowControllers.last
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Silo", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Silo", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Silo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File Menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")

        let newWindowItem = fileMenu.addItem(withTitle: "New Window", action: #selector(AppDelegate.newWindow(_:)), keyEquivalent: "n")
        newWindowItem.keyEquivalentModifierMask = [.command]
        newWindowItem.target = self

        fileMenu.addItem(.separator())

        let openItem = fileMenu.addItem(withTitle: "Open", action: #selector(MainWindowController.openSelected(_:)), keyEquivalent: "o")
        openItem.keyEquivalentModifierMask = [.command]

        fileMenu.addItem(withTitle: "Quick Look", action: #selector(MainWindowController.toggleQuickLook(_:)), keyEquivalent: "")

        let infoItem = fileMenu.addItem(withTitle: "Get Info", action: #selector(MainWindowController.showInfo(_:)), keyEquivalent: "i")
        infoItem.keyEquivalentModifierMask = [.command]

        fileMenu.addItem(.separator())

        let newFolderItem = fileMenu.addItem(withTitle: "New Folder", action: #selector(MainWindowController.newFolder(_:)), keyEquivalent: "N")
        newFolderItem.keyEquivalentModifierMask = [.command, .shift]

        let renameItem = fileMenu.addItem(
            withTitle: "Rename",
            action: #selector(MainWindowController.renameSelected(_:)),
            keyEquivalent: String(UnicodeScalar(NSF2FunctionKey)!)
        )
        renameItem.keyEquivalentModifierMask = []

        fileMenu.addItem(.separator())

        let trashItem = fileMenu.addItem(
            withTitle: "Move to Trash",
            action: #selector(MainWindowController.moveToTrash(_:)),
            keyEquivalent: String(UnicodeScalar(NSBackspaceCharacter)!)
        )
        trashItem.keyEquivalentModifierMask = [.command]

        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit Menu
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")

        let copyPathItem = editMenu.addItem(
            withTitle: "Copy Full Path",
            action: #selector(MainWindowController.copyFullPath(_:)),
            keyEquivalent: "c"
        )
        copyPathItem.keyEquivalentModifierMask = [.command, .option]

        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Select All", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Filter Current Folder", action: #selector(MainWindowController.focusFilter(_:)), keyEquivalent: "f")

        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // View Menu
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")

        let hiddenItem = viewMenu.addItem(
            withTitle: "Toggle Hidden Files",
            action: #selector(MainWindowController.toggleHiddenFiles(_:)),
            keyEquivalent: "."
        )
        hiddenItem.keyEquivalentModifierMask = [.command, .shift]

        viewMenu.addItem(
            withTitle: "Toggle Folders First",
            action: #selector(MainWindowController.toggleFoldersFirst(_:)),
            keyEquivalent: ""
        )
        viewMenu.addItem(.separator())
        viewMenu.addItem(withTitle: "Refresh", action: #selector(MainWindowController.refresh(_:)), keyEquivalent: "r")

        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        // Go Menu
        let goMenuItem = NSMenuItem()
        let goMenu = NSMenu(title: "Go")

        goMenu.addItem(withTitle: "Back", action: #selector(MainWindowController.navigateBack(_:)), keyEquivalent: "[")
        goMenu.addItem(withTitle: "Forward", action: #selector(MainWindowController.navigateForward(_:)), keyEquivalent: "]")

        let upItem = goMenu.addItem(
            withTitle: "Enclosing Folder",
            action: #selector(MainWindowController.navigateUp(_:)),
            keyEquivalent: String(UnicodeScalar(NSUpArrowFunctionKey)!)
        )
        upItem.keyEquivalentModifierMask = [.command]

        goMenu.addItem(.separator())
        goMenu.addItem(withTitle: "Go to Path…", action: #selector(MainWindowController.focusPathBar(_:)), keyEquivalent: "l")
        goMenu.addItem(withTitle: "Add Current Folder to Favorites", action: #selector(MainWindowController.toggleCurrentFolderFavorite(_:)), keyEquivalent: "d")

        goMenuItem.submenu = goMenu
        mainMenu.addItem(goMenuItem)

        // Window Menu
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}
