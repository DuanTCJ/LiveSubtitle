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
            button.action = #selector(handleStatusClick(_:))
            button.target = self
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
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

    @objc private func handleStatusClick(_ sender: AnyObject?) {
        let event = NSApp.currentEvent
        let isRightClick = (event?.type == .rightMouseUp) ||
            (event?.type == .leftMouseUp && (event?.modifierFlags.contains(.control) ?? false))
        if isRightClick {
            if popover.isShown {
                popover.performClose(sender)
            }
            showContextMenu()
        } else {
            togglePopover(sender)
        }
    }

    private func showContextMenu() {
        guard let button = statusItem.button else { return }
        let menu = NSMenu()

        let toggleTitle = appState.isRecording ? "停止录制" : "开始录制"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(menuToggleRecording), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let managerItem = NSMenuItem(title: "管理与设置…", action: #selector(menuOpenManager), keyEquivalent: "")
        managerItem.target = self
        menu.addItem(managerItem)

        let logsItem = NSMenuItem(title: "打开文本日志", action: #selector(menuOpenLogs), keyEquivalent: "")
        logsItem.target = self
        menu.addItem(logsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出实时字幕", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        button.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuToggleRecording() {
        appState.toggleRecording()
    }

    @objc private func menuOpenManager() {
        appState.openManagerWindow()
    }

    @objc private func menuOpenLogs() {
        appState.openLogsFolder()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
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
        let state = AppState()
        self.appState = state
        state.applyActivationPolicy()
        let bar = StatusBarController(appState: state)
        self.statusBar = bar

        if CommandLine.arguments.contains("--open-review") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                state.openManagerWindow()
                bar.showPopover()
            }
        } else {
            presentFirstLaunchWhisperTipIfNeeded(appState: state)
        }
    }

    private func presentFirstLaunchWhisperTipIfNeeded(appState: AppState) {
        let key = "LiveSubtitle.hasShownFirstLaunchWhisperTip"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "欢迎使用实时字幕"
            if AppState.supportsAppleSpeech {
                alert.informativeText = "默认内置 macOS听写API 与离线翻译，开箱即用。\n\n如需更高精度及多语种转写，需要从 HuggingFace 下载 Whisper MLX 模型并安装 Apple MLX 框架，可随时前往「管理与设置 → 扩展与依赖」进行安装。"
            } else {
                alert.informativeText = "当前为 macOS 15 系统，已内置 Apple 离线翻译；实时语音识别需使用 Whisper MLX。\n\n请先前往「管理与设置 → 扩展与依赖」一键安装 Python 3.12 + MLX 框架并下载 Whisper MLX 模型。"
            }
            alert.addButton(withTitle: "前往安装")
            alert.addButton(withTitle: "知道了")
            let response = alert.runModal()
            if response == .alertFirstButtonReturn {
                appState.openManagerWindow()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            appState?.openManagerWindow()
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let state = appState, state.isRecording || state.isFinishing else {
            return .terminateNow
        }
        state.requestQuit()
        return .terminateLater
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
            let code = SystemAudioTap.runDiagnostic(seconds: 5)
            exit(code)
        }

        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = LiveSubtitleAppDelegate()
            app.delegate = delegate
            app.run()
        }
    }
}
