import AppKit
import Foundation

@MainActor
public final class KeyboardMonitor: EventSource, @unchecked Sendable {
    public let sourceId: String = "keyboard"

    private let addGlobalMonitor: (@escaping (NSEvent) -> Void) -> Any?
    private let addLocalMonitor: (@escaping (NSEvent) -> NSEvent?) -> Any?
    private let removeMonitor: (Any) -> Void

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var isStarted = false
    private var publicationTracker: EventPublicationTracker?

    public init(
        addGlobalMonitor: @escaping (@escaping (NSEvent) -> Void) -> Any? = { handler in
            NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handler)
        },
        addLocalMonitor: @escaping (@escaping (NSEvent) -> NSEvent?) -> Any? = { handler in
            NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: handler)
        },
        removeMonitor: @escaping (Any) -> Void = { monitor in
            NSEvent.removeMonitor(monitor)
        }
    ) {
        self.addGlobalMonitor = addGlobalMonitor
        self.addLocalMonitor = addLocalMonitor
        self.removeMonitor = removeMonitor
    }

    public func start(publishingTo eventBus: EventBus) async {
        guard !isStarted else {
            return
        }

        isStarted = true
        let publicationTracker = EventPublicationTracker()
        self.publicationTracker = publicationTracker

        globalMonitor = addGlobalMonitor { event in
            guard let hotkey = Self.hotkeyEvent(for: event) else { return }
            publicationTracker.publish(hotkey, to: eventBus)
        }

        localMonitor = addLocalMonitor { event in
            guard let hotkey = Self.hotkeyEvent(for: event) else { return event }
            publicationTracker.publish(hotkey, to: eventBus)
            return nil
        }
    }

    public func stop() async {
        publicationTracker?.stopAccepting()
        if let globalMonitor {
            removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }

        if let localMonitor {
            removeMonitor(localMonitor)
            self.localMonitor = nil
        }

        isStarted = false
        await publicationTracker?.drain()
        publicationTracker = nil
    }

    private static func hotkeyEvent(for event: NSEvent) -> AppEvent? {
        let modifiers = event.modifierFlags
        guard isChatHotkey(keyCode: event.keyCode, modifierFlags: modifiers)
            || isPauseHotkey(keyCode: event.keyCode, modifierFlags: modifiers) else { return nil }
        return .hotkeyPressed(keyCode: event.keyCode, modifiers: UInt32(modifiers.rawValue))
    }

    /// KuroCat's pause hotkey (Option+Shift+P) toggles the companions without a menu trip.
    public static func isPauseHotkey(keyCode: UInt16, modifiers: UInt32) -> Bool {
        isPauseHotkey(keyCode: keyCode, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(modifiers)))
    }

    public static func isPauseHotkey(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        keyCode == 35 && modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .isSuperset(of: [.option, .shift])
    }

    public static func isChatHotkey(keyCode: UInt16, modifiers: UInt32) -> Bool {
        isChatHotkey(
            keyCode: keyCode,
            modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(modifiers))
        )
    }

    public static func isChatHotkey(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags
    ) -> Bool {
        keyCode == 9 &&
            modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .isSuperset(of: [.command, .shift])
    }
}
