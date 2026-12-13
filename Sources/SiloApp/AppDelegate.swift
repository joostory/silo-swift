import AppKit
import SiloCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindowController: MainWindowController?
    private let initialTarget: ResolvedTarget

    init(initialTarget: ResolvedTarget) {
        self.initialTarget = initialTarget
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()

        let controller = MainWindowController(initialTarget: initialTarget)
        self.mainWindowController = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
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
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}
