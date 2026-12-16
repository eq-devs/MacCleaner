import SwiftUI

@main
enum Main {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--auto") {
            Auto.runNow(dry: args.contains("--dry-run"))
        } else {
            MacCleanerApp.main()
        }
    }
}

struct MacCleanerApp: App {
    @NSApplicationDelegateAdaptor var delegate: Delegate

    var body: some Scene {
        WindowGroup("Mac Cleaner") { ContentView() }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentMinSize)
            .defaultSize(width: 1000, height: 690)
    }
}

// Closing the window quits, so every open starts with a fresh scan.
final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
}
