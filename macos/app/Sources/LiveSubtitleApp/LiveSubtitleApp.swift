import AppKit
import SwiftUI

final class LiveSubtitleAppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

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
    }

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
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
        LiveSubtitleApp.main()
    }
}

struct LiveSubtitleApp: App {
    @NSApplicationDelegateAdaptor(LiveSubtitleAppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState()

    init() {
        if CommandLine.arguments.contains("--open-review") {
            let state = _appState.wrappedValue
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                state.openReviewWindows()
            }
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(appState: appState)
                .onAppear {
                    let state = appState
                    appDelegate.onTerminate = {
                        Task { @MainActor in
                            state.shutdown()
                        }
                    }
                }
        } label: {
            Image(systemName: appState.isRecording ? "captions.bubble.fill" : "captions.bubble")
                .symbolRenderingMode(.hierarchical)
        }
        .menuBarExtraStyle(.window)
    }
}
