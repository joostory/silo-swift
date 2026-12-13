import AppKit
import SiloCore

let target = PathResolver.resolveCLIArguments(CommandLine.arguments)

let app = NSApplication.shared
app.setActivationPolicy(.regular)

let delegate = AppDelegate(initialTarget: target)
app.delegate = delegate
app.run()
