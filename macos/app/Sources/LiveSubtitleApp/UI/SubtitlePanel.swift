import AppKit
import SwiftUI

/// Top-most pass-through overlay view that registers native 9-slice WindowServer
/// cursor rects (4 corners + 4 edges with `NSCursor.frameResize` + center `openHand`)
/// and tracks pointer enter/exit for the 5s post-stop auto-hide timer.
private final class OverlayCursorTrackingView: NSView {
    var onMouseMoved: ((NSPoint) -> Void)?
    var onPointerChanged: ((Bool) -> Void)?
    var edgeThickness: CGFloat = 14
    var cornerSize: CGFloat = 24
    var isInteractive: Bool = true {
        didSet {
            window?.invalidateCursorRects(for: self)
        }
    }

    private var trackingArea: NSTrackingArea?

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        guard isInteractive else { return }

        let b = bounds
        guard b.width > 0, b.height > 0 else { return }
        let e = min(edgeThickness, b.width / 3, b.height / 3)
        let c = min(cornerSize, b.width / 3, b.height / 3)

        // 4 corners (AppKit coordinates: y=0 is bottom, y=maxY is top)
        addCursorRect(NSRect(x: 0, y: b.height - c, width: c, height: c),
                      cursor: .frameResize(position: .topLeft, directions: .all))
        addCursorRect(NSRect(x: b.width - c, y: b.height - c, width: c, height: c),
                      cursor: .frameResize(position: .topRight, directions: .all))
        addCursorRect(NSRect(x: 0, y: 0, width: c, height: c),
                      cursor: .frameResize(position: .bottomLeft, directions: .all))
        addCursorRect(NSRect(x: b.width - c, y: 0, width: c, height: c),
                      cursor: .frameResize(position: .bottomRight, directions: .all))

        // 4 edges
        if b.width > c * 2 {
            addCursorRect(NSRect(x: c, y: b.height - e, width: b.width - c * 2, height: e),
                          cursor: .frameResize(position: .top, directions: .all))
            addCursorRect(NSRect(x: c, y: 0, width: b.width - c * 2, height: e),
                          cursor: .frameResize(position: .bottom, directions: .all))
        }
        if b.height > c * 2 {
            addCursorRect(NSRect(x: 0, y: c, width: e, height: b.height - c * 2),
                          cursor: .frameResize(position: .left, directions: .all))
            addCursorRect(NSRect(x: b.width - e, y: c, width: e, height: b.height - c * 2),
                          cursor: .frameResize(position: .right, directions: .all))
        }

        // Center drag area
        if b.width > e * 2 && b.height > e * 2 {
            addCursorRect(NSRect(x: e, y: e, width: b.width - e * 2, height: b.height - e * 2),
                          cursor: .openHand)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onPointerChanged?(true)
        onMouseMoved?(event.locationInWindow)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onMouseMoved?(event.locationInWindow)
    }

    override func cursorUpdate(with event: NSEvent) {
        onMouseMoved?(event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onPointerChanged?(false)
    }
}

/// Floating NSPanel with true mouse pass-through during recording,
/// plus reliable drag-to-move and 8-direction resizing with native macOS 15+ resize cursors.
final class SubtitleFloatingPanel: NSPanel {
    override var canBecomeKey: Bool { !ignoresMouseEvents }
    override var canBecomeMain: Bool { false }

    var onGeometryChanged: ((NSRect) -> Void)?
    var onUserActivity: (() -> Void)?
    private(set) var isPointerInside = false
    private var isTrackingGesture = false
    var isUserInteracting: Bool { isPointerInside || isTrackingGesture }

    private struct ResizeEdges: OptionSet {
        let rawValue: Int
        static let left = ResizeEdges(rawValue: 1 << 0)
        static let right = ResizeEdges(rawValue: 1 << 1)
        static let top = ResizeEdges(rawValue: 1 << 2)
        static let bottom = ResizeEdges(rawValue: 1 << 3)
    }

    private let edgeHitThickness: CGFloat = 14
    private let cornerGripSize: CGFloat = 24

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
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

    func setPointerInside(_ inside: Bool) {
        isPointerInside = inside
        onUserActivity?()
        if !inside && !isTrackingGesture {
            NSCursor.arrow.set()
        }
    }

    func handleHover(at windowPoint: NSPoint) {
        isPointerInside = true
        onUserActivity?()
        guard !ignoresMouseEvents, !isTrackingGesture else { return }
        let edges = hitEdges(at: windowPoint)
        if edges.isEmpty,
           let content = contentView,
           let hit = content.hitTest(windowPoint),
           isInteractiveControl(hit) {
            NSCursor.arrow.set()
            return
        }
        cursor(for: edges).set()
    }

    private func hitEdges(at windowPoint: NSPoint) -> ResizeEdges {
        let b = NSRect(origin: .zero, size: frame.size)
        var edges: ResizeEdges = []

        // 4 corners
        if windowPoint.x <= cornerGripSize && windowPoint.y >= b.maxY - cornerGripSize {
            return [.left, .top]
        }
        if windowPoint.x >= b.maxX - cornerGripSize && windowPoint.y >= b.maxY - cornerGripSize {
            return [.right, .top]
        }
        if windowPoint.x <= cornerGripSize && windowPoint.y <= cornerGripSize {
            return [.left, .bottom]
        }
        if windowPoint.x >= b.maxX - cornerGripSize && windowPoint.y <= cornerGripSize {
            return [.right, .bottom]
        }

        // 4 edges
        if windowPoint.x <= edgeHitThickness { edges.insert(.left) }
        if windowPoint.x >= b.maxX - edgeHitThickness { edges.insert(.right) }
        if windowPoint.y <= edgeHitThickness { edges.insert(.bottom) }
        if windowPoint.y >= b.maxY - edgeHitThickness { edges.insert(.top) }
        return edges
    }

    private func cursor(for edges: ResizeEdges) -> NSCursor {
        if edges.contains(.top) && edges.contains(.left) {
            return .frameResize(position: .topLeft, directions: .all)
        }
        if edges.contains(.top) && edges.contains(.right) {
            return .frameResize(position: .topRight, directions: .all)
        }
        if edges.contains(.bottom) && edges.contains(.left) {
            return .frameResize(position: .bottomLeft, directions: .all)
        }
        if edges.contains(.bottom) && edges.contains(.right) {
            return .frameResize(position: .bottomRight, directions: .all)
        }
        if edges.contains(.left) {
            return .frameResize(position: .left, directions: .all)
        }
        if edges.contains(.right) {
            return .frameResize(position: .right, directions: .all)
        }
        if edges.contains(.top) {
            return .frameResize(position: .top, directions: .all)
        }
        if edges.contains(.bottom) {
            return .frameResize(position: .bottom, directions: .all)
        }
        return .openHand
    }

    override func sendEvent(_ event: NSEvent) {
        guard !ignoresMouseEvents else {
            super.sendEvent(event)
            return
        }

        switch event.type {
        case .mouseMoved, .cursorUpdate:
            super.sendEvent(event)
            handleHover(at: event.locationInWindow)

        case .leftMouseDown:
            if !isKeyWindow {
                makeKey()
            }
            let pt = event.locationInWindow
            let edges = hitEdges(at: pt)
            let startMouse = NSEvent.mouseLocation
            if !edges.isEmpty {
                trackResize(edges: edges, startMouse: startMouse, startFrame: frame)
                return
            }
            // Let interactive buttons in LongOverlayView handle clicks normally
            if let content = contentView,
               let hit = content.hitTest(pt),
               isInteractiveControl(hit) {
                super.sendEvent(event)
                return
            }
            trackMove(startMouse: startMouse, startOrigin: frame.origin)
            return

        default:
            super.sendEvent(event)
        }
    }

    private func isInteractiveControl(_ view: NSView) -> Bool {
        var cur: NSView? = view
        while let v = cur {
            if v is NSControl { return true }
            cur = v.superview
        }
        return false
    }

    private func trackMove(startMouse: NSPoint, startOrigin: NSPoint) {
        isTrackingGesture = true
        NSCursor.closedHand.push()
        defer {
            NSCursor.pop()
            isTrackingGesture = false
            let pt = convertPoint(fromScreen: NSEvent.mouseLocation)
            if NSRect(origin: .zero, size: frame.size).contains(pt) {
                handleHover(at: pt)
            } else {
                NSCursor.arrow.set()
            }
        }

        trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { [weak self] event, stop in
            guard let self, let event else {
                stop.pointee = true
                return
            }
            NSCursor.closedHand.set()
            let screenMouse = NSEvent.mouseLocation
            let dx = screenMouse.x - startMouse.x
            let dy = screenMouse.y - startMouse.y
            self.setFrameOrigin(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))

            if event.type == .leftMouseUp {
                self.onGeometryChanged?(self.frame)
                stop.pointee = true
            }
        }
    }

    private func trackResize(edges: ResizeEdges, startMouse: NSPoint, startFrame: NSRect) {
        let activeCursor = cursor(for: edges)
        isTrackingGesture = true
        activeCursor.push()
        defer {
            NSCursor.pop()
            isTrackingGesture = false
            let pt = convertPoint(fromScreen: NSEvent.mouseLocation)
            if NSRect(origin: .zero, size: frame.size).contains(pt) {
                handleHover(at: pt)
            } else {
                NSCursor.arrow.set()
            }
        }

        trackEvents(
            matching: [.leftMouseDragged, .leftMouseUp],
            timeout: NSEvent.foreverDuration,
            mode: .eventTracking
        ) { [weak self] event, stop in
            guard let self, let event else {
                stop.pointee = true
                return
            }
            activeCursor.set()
            let screenMouse = NSEvent.mouseLocation
            let dx = screenMouse.x - startMouse.x
            let dy = screenMouse.y - startMouse.y
            var next = startFrame

            if edges.contains(.right) {
                next.size.width = self.clamp(startFrame.width + dx, min: self.minSize.width, max: self.maxSize.width)
            }
            if edges.contains(.left) {
                let newW = self.clamp(startFrame.width - dx, min: self.minSize.width, max: self.maxSize.width)
                next.origin.x = startFrame.maxX - newW
                next.size.width = newW
            }
            if edges.contains(.top) {
                next.size.height = self.clamp(startFrame.height + dy, min: self.minSize.height, max: self.maxSize.height)
            }
            if edges.contains(.bottom) {
                let newH = self.clamp(startFrame.height - dy, min: self.minSize.height, max: self.maxSize.height)
                next.origin.y = startFrame.maxY - newH
                next.size.height = newH
            }

            self.setFrame(next, display: true)

            if event.type == .leftMouseUp {
                self.onGeometryChanged?(self.frame)
                stop.pointee = true
            }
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
    private var cursorTracker: OverlayCursorTrackingView?

    var isUserInteracting: Bool {
        panel?.isUserInteracting ?? false
    }

    init(appState: AppState) {
        self.appState = appState
    }

    func show(activateIfInteractive: Bool = false) {
        ensurePanel()
        updateLayout()
        let passthru = appState.effectivePassthru
        updatePassthru(passthru)
        if activateIfInteractive && !passthru {
            NSApp.activate(ignoringOtherApps: true)
            panel?.makeKeyAndOrderFront(nil)
        } else {
            panel?.orderFrontRegardless()
        }
        if let tracker = cursorTracker {
            panel?.invalidateCursorRects(for: tracker)
        }
    }

    func hide() {
        panel?.orderOut(nil)
    }

    func updatePassthru(_ enabled: Bool) {
        panel?.ignoresMouseEvents = enabled
        cursorTracker?.isInteractive = !enabled
        if enabled {
            NSCursor.arrow.set()
        } else if let tracker = cursorTracker {
            panel?.invalidateCursorRects(for: tracker)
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
        if let tracker = cursorTracker {
            panel.invalidateCursorRects(for: tracker)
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
        p.onGeometryChanged = { [weak appState] newFrame in
            Task { @MainActor in
                appState?.updateOverlayCustomFrame(newFrame)
            }
        }
        p.onUserActivity = { [weak appState] in
            Task { @MainActor in
                appState?.noteOverlayActivity()
            }
        }

        let container = NSView(frame: NSRect(origin: .zero, size: initial.size))
        container.autoresizingMask = [.width, .height]

        let root = SubtitleOverlayRootView(appState: appState)
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)

        let tracker = OverlayCursorTrackingView(frame: container.bounds)
        tracker.autoresizingMask = [.width, .height]
        tracker.onMouseMoved = { [weak p] pt in
            p?.handleHover(at: pt)
        }
        tracker.onPointerChanged = { [weak p] inside in
            p?.setPointerInside(inside)
        }
        container.addSubview(tracker)

        p.contentView = container
        self.panel = p
        self.hostingView = hosting
        self.cursorTracker = tracker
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
