import AppKit
import SwiftUI

/// Lightweight pass-through view that only tracks pointer enter/exit for the
/// post-stop 5s auto-hide timer without interfering with WindowServer cursors.
private final class OverlayPointerTrackingView: NSView {
    var onPointerChanged: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onPointerChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onPointerChanged?(false)
    }
}

/// Non-activating, full-screen-auxiliary floating NSPanel with true mouse pass-through.
/// Uses `.titled + .fullSizeContentView + .resizable + .nonactivatingPanel` (with titlebar
/// hidden and transparent) so macOS WindowServer natively provides 8-direction resize cursors
/// and smooth resizing even when this `.accessory` app is inactive.
final class SubtitleFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.titled, .fullSizeContentView, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
    }
}

@MainActor
final class SubtitlePanelController: NSObject, NSWindowDelegate {
    private unowned let appState: AppState
    private var panel: SubtitleFloatingPanel?
    private var hostingView: NSHostingView<SubtitleOverlayRootView>?
    private var isApplyingLayout = false
    private var isPointerInside = false
    private var isLiveResizing = false
    private var saveGeometryTask: Task<Void, Never>?

    var isUserInteracting: Bool {
        isPointerInside || isLiveResizing
    }

    init(appState: AppState) {
        self.appState = appState
        super.init()
    }

    func show() {
        ensurePanel()
        updateLayout()
        updatePassthru(appState.effectivePassthru)
        panel?.orderFrontRegardless()
    }

    func hide() {
        isPointerInside = false
        isLiveResizing = false
        saveGeometryTask?.cancel()
        panel?.orderOut(nil)
    }

    func updatePassthru(_ enabled: Bool) {
        panel?.ignoresMouseEvents = enabled
        panel?.isMovableByWindowBackground = !enabled
        if enabled {
            isPointerInside = false
        }
    }

    func updateLayout() {
        guard let panel else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = screen?.visibleFrame ?? frame

        let targetRect: NSRect
        switch appState.overlayMode {
        case .caption:
            panel.minSize = NSSize(width: 280, height: 64)
            panel.maxSize = NSSize(width: frame.width - 24, height: frame.height * 0.7)
            let cap = appState.config.appearance.caption
            if let cx = cap.custom_x, let cy = cap.custom_y,
               let cw = cap.custom_width, let ch = cap.custom_height {
                targetRect = clampToScreen(NSRect(x: cx, y: cy, width: cw, height: ch), bounds: frame)
            } else {
                let width = max(360, min(frame.width - 80, frame.width * cap.width_pct))
                let extraBilingualHeight: Double = (appState.translateEnabled && appState.bilingualLayout != .translationOnly) ? 44 : 0
                let height = max(76, cap.height + extraBilingualHeight)
                let x = frame.midX - width / 2.0
                let y = visible.minY + cap.bottom_margin
                targetRect = NSRect(x: x, y: y, width: width, height: height)
            }

        case .long:
            panel.minSize = NSSize(width: 280, height: 200)
            panel.maxSize = NSSize(width: frame.width * 0.85, height: frame.height * 0.92)
            let lng = appState.config.appearance.long
            if let cx = lng.custom_x, let cy = lng.custom_y,
               let cw = lng.custom_width, let ch = lng.custom_height {
                targetRect = clampToScreen(NSRect(x: cx, y: cy, width: cw, height: ch), bounds: frame)
            } else {
                let width = max(320, min(frame.width * 0.5, lng.width))
                let height = max(280, visible.height * lng.height_pct)
                let x = visible.maxX - width - lng.right_margin
                let y = visible.midY - height / 2.0
                targetRect = NSRect(x: x, y: y, width: width, height: height)
            }
        }

        isApplyingLayout = true
        panel.setFrame(targetRect, display: true, animate: true)
        isApplyingLayout = false
    }

    // MARK: - NSWindowDelegate

    func windowWillStartLiveResize(_ notification: Notification) {
        isLiveResizing = true
        appState.noteOverlayActivity()
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        isLiveResizing = false
        guard !isApplyingLayout, let panel else { return }
        saveGeometryTask?.cancel()
        appState.updateOverlayCustomFrame(panel.frame)
    }

    func windowDidResize(_ notification: Notification) {
        guard !isApplyingLayout, let panel else { return }
        scheduleSaveGeometry(panel.frame)
    }

    func windowDidMove(_ notification: Notification) {
        guard !isApplyingLayout, let panel else { return }
        scheduleSaveGeometry(panel.frame)
    }

    private func scheduleSaveGeometry(_ rect: NSRect) {
        appState.noteOverlayActivity()
        saveGeometryTask?.cancel()
        saveGeometryTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            self?.appState.updateOverlayCustomFrame(rect)
        }
    }

    private func clampToScreen(_ rect: NSRect, bounds: NSRect) -> NSRect {
        let w = min(max(rect.width, 280), bounds.width - 20)
        let h = min(max(rect.height, 64), bounds.height - 40)
        let x = min(max(rect.origin.x, bounds.minX), bounds.maxX - w)
        let y = min(max(rect.origin.y, bounds.minY), bounds.maxY - h)
        return NSRect(x: x, y: y, width: w, height: h)
    }

    private func ensurePanel() {
        if panel != nil { return }
        let initial = NSRect(x: 300, y: 80, width: 640, height: 100)
        let p = SubtitleFloatingPanel(contentRect: initial)
        p.delegate = self

        let container = NSView(frame: NSRect(origin: .zero, size: initial.size))
        container.autoresizingMask = [.width, .height]

        let root = SubtitleOverlayRootView(appState: appState)
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)

        let tracker = OverlayPointerTrackingView(frame: container.bounds)
        tracker.autoresizingMask = [.width, .height]
        tracker.onPointerChanged = { [weak self] inside in
            Task { @MainActor in
                self?.isPointerInside = inside
                self?.appState.noteOverlayActivity()
            }
        }
        container.addSubview(tracker)

        p.contentView = container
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
        .ignoresSafeArea()
    }
}
