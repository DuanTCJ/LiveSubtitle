import AppKit
import SwiftUI

/// Non-activating, full-screen-auxiliary floating NSPanel with true mouse pass-through.
final class SubtitleFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
    }
}

@MainActor
final class SubtitlePanelController {
    private unowned let appState: AppState
    private var panel: SubtitleFloatingPanel?
    private var hostingView: NSHostingView<SubtitleOverlayRootView>?

    init(appState: AppState) {
        self.appState = appState
    }

    func show() {
        ensurePanel()
        updateLayout()
        updatePassthru(appState.passthru)
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    func updatePassthru(_ enabled: Bool) {
        panel?.ignoresMouseEvents = enabled
    }

    func updateLayout() {
        guard let panel else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = screen?.visibleFrame ?? frame

        let targetRect: NSRect
        switch appState.overlayMode {
        case .caption:
            let cap = appState.config.appearance.caption
            let width = max(360, min(frame.width - 80, frame.width * cap.width_pct))
            let height = max(72, cap.height + (appState.translateEnabled ? 34 : 0))
            let x = frame.midX - width / 2.0
            let y = visible.minY + cap.bottom_margin
            targetRect = NSRect(x: x, y: y, width: width, height: height)

        case .long:
            let lng = appState.config.appearance.long
            let width = max(320, min(frame.width * 0.5, lng.width))
            let height = max(280, visible.height * lng.height_pct)
            let x = visible.maxX - width - lng.right_margin
            let y = visible.midY - height / 2.0
            targetRect = NSRect(x: x, y: y, width: width, height: height)
        }

        panel.setFrame(targetRect, display: true, animate: true)
    }

    private func ensurePanel() {
        if panel != nil { return }
        let initial = NSRect(x: 300, y: 80, width: 640, height: 100)
        let p = SubtitleFloatingPanel(contentRect: initial)
        let root = SubtitleOverlayRootView(appState: appState)
        let hosting = NSHostingView(rootView: root)
        hosting.frame = initial
        hosting.autoresizingMask = [.width, .height]
        p.contentView = hosting

        self.panel = p
        self.hostingView = hosting
    }
}

struct SubtitleOverlayRootView: View {
    @ObservedObject var appState: AppState

    var body: some View {
        Group {
            switch appState.overlayMode {
            case .caption:
                CaptionOverlayView(appState: appState)
            case .long:
                LongOverlayView(appState: appState)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
