import AppKit
import Combine
import SwiftUI

@MainActor
final class StatusBarController: NSObject {
    private let appState: AppState
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var cancellables: Set<AnyCancellable> = []

    init(appState: AppState) {
        self.appState = appState
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        popover.behavior = .transient
        popover.animates = true
        let hosting = NSHostingController(rootView: MenuBarPopoverView(appState: appState))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting

        if let button = statusItem.button {
            button.action = #selector(togglePopover(_:))
            button.target = self
            updateIcon(recording: false)
        }

        appState.$isRecording
            .receive(on: RunLoop.main)
            .sink { [weak self] recording in
                self?.updateIcon(recording: recording)
            }
            .store(in: &cancellables)
    }

    private func updateIcon(recording: Bool) {
        guard let button = statusItem.button else { return }
        let name = recording ? "captions.bubble.fill" : "captions.bubble"
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "实时字幕")
        img?.isTemplate = true
        button.image = img
    }

    @objc func togglePopover(_ sender: AnyObject?) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            showPopover()
        }
    }

    func showPopover() {
        guard let button = statusItem.button else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }
}

@MainActor
final class LiveSubtitleAppDelegate: NSObject, NSApplicationDelegate {
    private var appState: AppState?
    private var statusBar: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Enforce single instance by bundle identifier
        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            let others = running.filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            if let existing = others.first {
                existing.activate(options: [])
                NSApp.terminate(nil)
                return
            }
        }
        NSApp.setActivationPolicy(.accessory)

        let state = AppState()
        self.appState = state
        let bar = StatusBarController(appState: state)
        self.statusBar = bar

        if CommandLine.arguments.contains("--open-review") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                state.openManagerWindow()
                bar.showPopover()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState?.shutdown()
    }
}

@main
struct LiveSubtitleMain {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--test-tap") {
            if #available(macOS 14.2, *) {
                let code = SystemAudioTap.runDiagnostic(seconds: 5)
                exit(code)
            } else {
                fputs("Requires macOS 14.2+\n", stderr)
                exit(1)
            }
        }

        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = LiveSubtitleAppDelegate()
            app.delegate = delegate
            app.run()
        }
    }
}
