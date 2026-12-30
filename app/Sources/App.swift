// Onylith (c) 2026. Source-available, not open source: PolyForm Noncommercial 1.0.0, or PolyForm Internal Use 1.0.0. See LICENSE; parts of others: THIRD_PARTY.md
import SwiftUI

struct DeleteKey: FocusedValueKey { typealias Value = () -> Void }
extension FocusedValues { var deleteChat: (() -> Void)? { get { self[DeleteKey.self] } set { self[DeleteKey.self] = newValue } } }

final class Boss: NSObject, NSApplicationDelegate {
    @MainActor static var desk: Desk!
    func applicationDidFinishLaunching(_ n: Notification) { NSWindow.allowsAutomaticWindowTabbing = false
        #if CHECKS
        if let i = CommandLine.arguments.firstIndex(of: "--shots") { MainActor.assumeIsolated { Shots.start(CommandLine.arguments[i + 1]) } }
        #endif
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { MainActor.assumeIsolated { let stays = Boss.desk.settings.server || Boss.desk.fetcher.active; if stays { Boss.desk.dropTemporary() }; return !stays } }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply { MainActor.assumeIsolated {
        guard Boss.desk.busy != nil else { return .terminateNow }
        let a = NSAlert(); a.messageText = "An answer is still being written"; a.informativeText = "If you quit now, only what is already there is kept."; a.addButton(withTitle: "Continue"); a.addButton(withTitle: "Quit \(Product.name)")
        guard a.runModal() == .alertSecondButtonReturn else { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeKeyAndOrderFront(nil); return .terminateCancel }; return .terminateNow
    } }
    func applicationWillTerminate(_ n: Notification) { MainActor.assumeIsolated { Boss.desk.quit() } }
}

struct OnylithApp: App {
    @NSApplicationDelegateAdaptor(Boss.self) var boss
    @StateObject private var desk: Desk
    init() { let d = Desk(); Boss.desk = d; _desk = StateObject(wrappedValue: d) }
    var body: some Scene {
        Window(Product.name, id: "main") {
            MainView().environmentObject(desk).task { if desk.settings.welcomed { desk.new(); desk.load() } }
        }.defaultSize(width: 1080, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) { Button("New chat") { desk.new() }.keyboardShortcut("n"); Button("New temporary chat") { desk.new(temporary: true) }.keyboardShortcut("n", modifiers: [.command, .shift]) }
            CommandGroup(replacing: .saveItem) { Button("Save chat as a file…") { if let c = desk.current { desk.export(c) } }.keyboardShortcut("s").disabled(desk.current?.messages.isEmpty ?? true); DeleteCommand() }
            CommandGroup(after: .toolbar) { Button("Larger text") { desk.settings.textSize = min(24, desk.settings.textSize + 1) }.keyboardShortcut("+"); Button("Smaller text") { desk.settings.textSize = max(11, desk.settings.textSize - 1) }.keyboardShortcut("-"); Button("Normal text size") { desk.settings.textSize = 14 }.keyboardShortcut("0"); Divider() }
            CommandGroup(replacing: .help) { Button("Show technical log") { NSWorkspace.shared.activateFileViewerSelecting([Place.log]) }; Button("Licences") { NSWorkspace.shared.open(Engine.parts.appendingPathComponent("licences", isDirectory: true)) } }
        }
        SwiftUI.Settings { SettingsView().environmentObject(desk) }
    }
}
struct DeleteCommand: View { @FocusedValue(\.deleteChat) var go; var body: some View { Button("Delete chat…") { go?() }.keyboardShortcut(.delete, modifiers: [.command, .shift]).disabled(go == nil) } }

@main struct Main {
    static func main() {
        #if CHECKS
        if CommandLine.arguments.contains("--check") { Checks.run() }
        #endif
        OnylithApp.main()
    }
}
