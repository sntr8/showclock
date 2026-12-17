import SwiftUI
import AppKit

@main
struct ShowClockApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var qlab = QLabManager()
    @StateObject private var display = DisplayWindowController()
    @StateObject private var miniWindow = MiniWindowController()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The first WindowGroup is the one macOS auto-opens at launch, so this
        // (not the theme editor below) is what appears on launch.
        WindowGroup(id: "main") {
            MainView(appDelegate: appDelegate)
                .environmentObject(settings)
                .environmentObject(qlab)
                .environmentObject(display)
                .environmentObject(miniWindow)
                .onAppear { appDelegate.display = display }
                .background(WindowAccessor { appDelegate.adoptMainWindow($0) })
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 480, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates...") {
                    UpdateChecker.check(interactive: true)
                }
            }
            CommandGroup(after: .appInfo) {
                Divider()
                ForEach(Array(settings.themes.enumerated()), id: \.element.id) { index, theme in
                    Button(theme.name) {
                        settings.selectedThemeID = theme.id
                        settings.save()
                    }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                }
            }
            CommandGroup(before: .windowList) {
                Button("ShowClock") { appDelegate.showMainWindow() }
                    .keyboardShortcut("0", modifiers: .command)
                Divider()
            }
            CommandGroup(after: .toolbar) {
                Button(settings.showQRCode ? "Hide QR Code" : "Show QR Code") {
                    guard settings.showQRCode else {
                        settings.showQRCode = true
                        return
                    }

                    let alert = NSAlert()
                    alert.messageText = "Hide QR Code"
                    alert.informativeText = "Before it goes: ShowClock is free and open-source. If you'd still like to support future updates, you can drop a tip on Ko-fi!"
                    alert.addButton(withTitle: "Visit Ko-fi")
                    alert.addButton(withTitle: "Just Hide QR")
                    // NSAlert's Return-key default is the first-added button, but the
                    // initial keyboard focus (what Space bar activates) is separate and
                    // doesn't follow — `initialFirstResponder` only actually takes when
                    // the alert runs as a sheet; for a plain runModal() application-modal
                    // alert, NSAlert reassigns focus internally regardless of what's set
                    // beforehand. Presenting as a sheet (anchored to whatever window is
                    // currently key) is what makes Space also trigger "Visit Ko-fi".
                    let finish: (NSApplication.ModalResponse) -> Void = { response in
                        if response == .alertFirstButtonReturn {
                            NSWorkspace.shared.open(URL(string: "https://ko-fi.com/sntr8")!)
                        }
                        settings.showQRCode = false
                    }
                    if let window = NSApp.keyWindow ?? NSApp.mainWindow {
                        alert.window.initialFirstResponder = alert.buttons[0]
                        alert.beginSheetModal(for: window, completionHandler: finish)
                    } else {
                        finish(alert.runModal())
                    }
                }
            }
        }

        WindowGroup(id: "theme-editor") {
            ThemeEditorView()
                .environmentObject(settings)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 500, height: 380)

        // SwiftUI wires this to Cmd+, and the app menu's "Settings..." item
        // automatically. Home for the rarely-touched knobs — as opposed to
        // MainView, which holds what you'd actually adjust show to show.
        Settings {
            AdvancedSettingsView(appDelegate: appDelegate)
                .environmentObject(settings)
                .environmentObject(qlab)
        }
    }
}

// Guards against accidentally quitting mid-show: Cmd+Q (or Dock > Quit)
// closes the clock display and drops the QLab connection instantly with no
// warning otherwise, which would be disruptive to do by accident during a
// live performance.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var display: DisplayWindowController?
    weak var mainWindow: NSWindow?
    private var closeKeyMonitor: Any?

    // The main window's close button and Cmd+W hide it instead of closing it.
    // Closed for real, it was gone for good mid-show: clicking the Dock icon
    // only reopens a window when the app has none visible, and the clock
    // display (or pop-out) always counts as one; the pop-out's toggle lives
    // in this window, so that was stranded too. Only a relaunch brought them
    // back. Hiding also keeps MainView alive, whose onAppear does once-only
    // work (QLab connect, auto-open, the update prompt) that a recreated
    // window would run again.
    func adoptMainWindow(_ window: NSWindow) {
        mainWindow = window
        if let closeButton = window.standardWindowButton(.closeButton) {
            closeButton.target = self
            closeButton.action = #selector(hideMainWindow)
        }
        // performClose: (what Cmd+W sends) closes the window directly rather
        // than going through the close button's action, so it's caught here.
        guard closeKeyMonitor == nil else { return }
        closeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.mainWindow,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers == "w" else { return event }
            self.hideMainWindow()
            return nil
        }
    }

    @objc func hideMainWindow() {
        mainWindow?.orderOut(nil)
    }

    func showMainWindow() {
        guard let mainWindow else { return }
        if mainWindow.isMiniaturized { mainWindow.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        mainWindow.makeKeyAndOrderFront(nil)
    }

    // Dock icon click. Always brings the main window back, rather than
    // AppKit's default of doing nothing while any window is visible.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMainWindow()
        return false
    }

    // A second launch (double-click, Spotlight, "open -a" from a script, etc.)
    // would otherwise run alongside the first, both trying to bind QLab's OSC
    // reply port (53001) — the loser saw a bare "Failed to bind port 53001" in
    // Settings with no hint why. Hand off to the already-running instance and
    // quit instead, before anything (including that bind) gets a chance to run.
    //
    // Matched by executable path, not bundleIdentifier: an unbundled dev
    // build (swift run / .build/debug/ShowClock) has no Info.plist, so
    // Bundle.main.bundleIdentifier is nil there and would never match.
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let executableURL = Bundle.main.executableURL else { return }
        let others = NSWorkspace.shared.runningApplications.filter {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
                && $0.executableURL == executableURL
        }
        guard let existing = others.first else { return }
        existing.activate()
        NSApp.terminate(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let display, display.isShowing else { return .terminateNow }

        let alert = NSAlert()
        alert.messageText = "The clock display is currently open."
        alert.informativeText = "Quitting will close it and disconnect from QLab."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }
}
