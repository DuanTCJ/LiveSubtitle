import AppKit
import SwiftUI

/// Non-activating, full-screen-auxiliary floating NSPanel with true mouse pass-through,
/// plus direct event-driven drag-to-move and 8-direction horizontal/vertical resizing
/// when pass-through is disabled (works reliably even with borderless + canBecomeKey = false).
final class SubtitleFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var onGeometryChanged: ((NSRect) -> Void)?

    private struct ResizeEdges: OptionSet {
        let rawValue: Int
        static let left = ResizeEdges(rawValue: 1 << 0)
        static let right = ResizeEdges(rawValue: 1 << 1)
        static let top = ResizeEdges(rawValue: 1 << 2)
        static let bottom = ResizeEdges(rawValue: 1 << 3)
    }

    private enum InteractionMode {
        case none
        case moving(startMouse: NSPoint, startOrigin: NSPoint)
        case resizing(edges: ResizeEdges, startMouse: NSPoint, startFrame: NSRect)
    }

    private var interaction: InteractionMode = .none
    private let edgeHitThickness: CGFloat = 12
    private let cornerGripSize: CGFloat = 24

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
        acceptsMouseMovedEvents = true
    }

    private func hitEdges(at windowPoint: NSPoint) -> ResizeEdges {
        let b = NSRect(origin: .zero, size: frame.size)
        var edges: ResizeEdges = []

        // Generous bottom-right corner grip
        if windowPoint.x >= b.maxX - cornerGripSize && windowPoint.y <= cornerGripSize {
            return [.right, .bottom]
        }
        if windowPoint.x <= edgeHitThickness { edges.insert(.left) }
        if windowPoint.x >= b.maxX - edgeHitThickness { edges.insert(.right) }
        if windowPoint.y <= edgeHitThickness { edges.insert(.bottom) }
        if windowPoint.y >= b.maxY - edgeHitThickness { edges.insert(.top) }
        return edges
    }

    private func updateCursor(for edges: ResizeEdges) {
        if edges.isEmpty {
            NSCursor.openHand.set()
            return
        }
        let horiz = edges.contains(.left) || edges.contains(.right)
        let vert = edges.contains(.top) || edges.contains(.bottom)
        if horiz && vert {
            NSCursor.crosshair.set()
        } else if horiz {
            NSCursor.resizeLeftRight.set()
        } else {
            NSCursor.resizeUpDown.set()
        }
    }

    override func sendEvent(_ event: NSEvent) {
        guard !ignoresMouseEvents else {
            super.sendEvent(event)
            return
        }

        switch event.type {
        case .mouseMoved:
            let edges = hitEdges(at: event.locationInWindow)
            updateCursor(for: edges)
            super.sendEvent(event)

        case .leftMouseDown:
            let pt = event.locationInWindow
            let edges = hitEdges(at: pt)
            let screenMouse = NSEvent.mouseLocation
            if !edges.isEmpty {
                interaction = .resizing(edges: edges, startMouse: screenMouse, startFrame: frame)
                updateCursor(for: edges)
                return
            }
            // Let top-right interactive buttons in LongOverlayView handle clicks normally
            if let content = contentView,
               let hit = content.hitTest(pt),
               hit is NSButton || hit.superview is NSButton {
                super.sendEvent(event)
                return
            }
            interaction = .moving(startMouse: screenMouse, startOrigin: frame.origin)
            NSCursor.closedHand.set()
            return

        case .leftMouseDragged:
            let screenMouse = NSEvent.mouseLocation
            switch interaction {
            case .moving(let startMouse, let startOrigin):
                let dx = screenMouse.x - startMouse.x
                let dy = screenMouse.y - startMouse.y
                setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
                return

            case .resizing(let edges, let startMouse, let startFrame):
                let dx = screenMouse.x - startMouse.x
                let dy = screenMouse.y - startMouse.y
                var next = startFrame

                if edges.contains(.right) {
                    next.size.width = clamp(startFrame.width + dx, min: minSize.width, max: maxSize.width)
                }
                if edges.contains(.left) {
                    let newW = clamp(startFrame.width - dx, min: minSize.width, max: maxSize.width)
                    next.origin.x = startFrame.maxX - newW
                    next.size.width = newW
                }
                if edges.contains(.top) {
                    next.size.height = clamp(startFrame.height + dy, min: minSize.height, max: maxSize.height)
                }
                if edges.contains(.bottom) {
                    let newH = clamp(startFrame.height - dy, min: minSize.height, max: maxSize.height)
                    next.origin.y = startFrame.maxY - newH
                    next.size.height = newH
                }

                setFrame(next, display: true)
                return

            case .none:
                super.sendEvent(event)
            }

        case .leftMouseUp:
            switch interaction {
            case .moving, .resizing:
                interaction = .none
                NSCursor.arrow.set()
                onGeometryChanged?(frame)
                return
            case .none:
                super.sendEvent(event)
            }

        default:
            super.sendEvent(event)
        }
    }

    private func clamp(_ value: CGFloat, min minVal: CGFloat, max maxVal: CGFloat) -> CGFloat {
        let upper = maxVal > minVal ? maxVal : .greatestFiniteMagnitude
        return Swift.min(Swift.max(value, minVal), upper)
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
        if enabled {
            NSCursor.arrow.set()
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

        panel.setFrame(targetRect, display: true, animate: true)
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
        p.onGeometryChanged = { [weak appState] newFrame in
            Task { @MainActor in
                appState?.updateOverlayCustomFrame(newFrame)
            }
        }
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
