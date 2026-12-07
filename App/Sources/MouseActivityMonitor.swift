import AppKit
import Carbon
import RenderEngine

@MainActor
final class MouseActivityMonitor {
    private var monitors: [Any] = []
    private var onActivity: ((CGPoint, PointerCompanionAction) -> Void)?
    private var nextMove = ContinuousClock.now

    func start(onActivity: @escaping (CGPoint, PointerCompanionAction) -> Void) {
        guard monitors.isEmpty else { return }
        self.onActivity = onActivity
        nextMove = .now
        let mask: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel
        ]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.receive(event) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.receive(event) }
            return event
        }) { monitors.append(local) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        onActivity = nil
    }

    isolated deinit { stop() }

    private func receive(_ event: NSEvent) {
        guard let onActivity, let action = Self.action(for: event) else { return }
        if action == .move {
            let now = ContinuousClock.now
            guard now >= nextMove else { return }
            nextMove = now.advanced(by: .milliseconds(16))
        }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !IsSecureEventInputEnabled() else { return }
        let cursor = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cursor) }) ?? NSScreen.main,
              let point = Self.normalizedPosition(cursor, in: screen.frame) else { return }
        // The raw event and absolute screen coordinates stay in this monitor.
        onActivity(point, action)
    }

    static func action(for event: NSEvent) -> PointerCompanionAction? {
        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: return .move
        case .leftMouseDown: return .leftClick
        case .rightMouseDown: return .rightClick
        case .otherMouseDown: return event.buttonNumber == 2 ? .wheelClick : nil
        case .scrollWheel:
            // Only the gesture start counts as a swipe; momentum and vertical scrolling stay wheel-only.
            if event.phase == .began, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
                return .swipe(rightward: event.scrollingDeltaX < 0)
            }
            let delta = event.scrollingDeltaY
            return delta.isFinite && delta != 0 ? .scroll(up: delta > 0) : nil
        default: return nil
        }
    }

    static func normalizedPosition(_ point: CGPoint, in screen: CGRect) -> CGPoint? {
        guard screen.width > 0, screen.height > 0 else { return nil }
        return CGPoint(
            x: min(1, max(0, (point.x - screen.minX) / screen.width)),
            y: min(1, max(0, (screen.maxY - point.y) / screen.height))
        )
    }
}
