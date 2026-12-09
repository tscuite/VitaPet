import Carbon
import CoreGraphics
import Foundation

/// KuroCat's macOS hook self-heals: its watchdog re-enables a disabled tap and rebuilds a dead one.
/// VitaPet keeps a single listen-only tap, but probes HID before the session tap and recovers the
/// same way. WeChat and other apps that turn on secure input disable keyboard taps; a tap can also
/// be disabled after a slow main-loop turn, and it cannot always be re-enabled in place.
@MainActor
final class TypingActivityMonitor {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var watchdog: Timer?
    private var deferredInstallTicks = 0
    private var onActivity: ((UInt16) -> Void)?
    private var onSecureInput: ((Bool) -> Void)?
    private var onRelease: ((UInt16) -> Void)?
    private var lastSecureInput: Bool?

    /// The offline check asserts the watchdog outlives a refused tap and stops with the feature.
    var isWatchdogRunning: Bool { watchdog != nil }

    func start(
        onActivity: @escaping (UInt16) -> Void,
        onSecureInput: ((Bool) -> Void)? = nil,
        onRelease: ((UInt16) -> Void)? = nil
    ) {
        self.onActivity = onActivity
        self.onSecureInput = onSecureInput
        self.onRelease = onRelease
        lastSecureInput = nil
        reportSecureInput()
        install()
        guard watchdog == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.recover() }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    func stop() {
        watchdog?.invalidate()
        watchdog = nil
        invalidateTap()
        onActivity = nil
        onRelease = nil
    }

    isolated deinit {
        stop()
    }

    private func invalidateTap() {
        if let source {
            CFRunLoopSourceInvalidate(source)
        }
        if let tap {
            CFMachPortInvalidate(tap)
        }
        source = nil
        tap = nil
    }

    /// HID is the first choice: KuroCat found session-level listen-only taps silently dropping
    /// keyboard events on macOS 15/26, notably from external Bluetooth keyboards.
    private func install() {
        guard tap == nil, CGPreflightListenEventAccess() else { return }
        deferredInstallTicks = 0
        guard let created = createTap(at: .cghidEventTap) ?? createTap(at: .cgSessionEventTap),
              let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0) else { return }
        tap = created
        source = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
    }

    private func createTap(at location: CGEventTapLocation) -> CFMachPort? {
        CGEvent.tapCreate(
            tap: location,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
                | (1 << CGEventType.flagsChanged.rawValue),
            callback: { _, type, event, context in
                if let context {
                    MainActor.assumeIsolated {
                        Unmanaged<TypingActivityMonitor>.fromOpaque(context)
                            .takeUnretainedValue().handle(type, event: event)
                    }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )
    }

    /// One in-place re-enable first, then a rebuild: permission granted after launch, secure input
    /// released, or a tap the system still refuses to wake all come back without relaunching.
    private func recover() {
        reportSecureInput()
        guard onActivity != nil else { return }
        guard let tap else {
            // The grant can arrive later, but a TCC preflight every tick is not free either.
            deferredInstallTicks += 1
            if deferredInstallTicks >= 5 {
                deferredInstallTicks = 0
                install()
            }
            return
        }
        if CGEvent.tapIsEnabled(tap: tap) { return }
        CGEvent.tapEnable(tap: tap, enable: true)
        guard !CGEvent.tapIsEnabled(tap: tap) else { return }
        invalidateTap()
        install()
    }

    /// Secure Input changes are invisible to the tap (the system withholds events), so the
    /// watchdog polls it and reports transitions for KuroCat's closed-eye effect.
    private func reportSecureInput() {
        let secure = IsSecureEventInputEnabled()
        guard lastSecureInput != secure else { return }
        lastSecureInput = secure
        onSecureInput?(secure)
    }

    private func handle(_ type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }
        // Key ups only end a bubble; they are still physical positions, never characters.
        if type == .keyUp, let onRelease, !IsSecureEventInputEnabled(),
           let key = UInt16(exactly: event.getIntegerValueField(.keyboardEventKeycode)) {
            onRelease(key)
            return
        }
        guard let onActivity,
              let key = Self.physicalKey(for: type, event: event, secure: IsSecureEventInputEnabled()) else { return }
        onActivity(key)
    }

    // Physical positions go directly to the renderer. Never extract Unicode or publish an event.
    static func physicalKey(for type: CGEventType, event: CGEvent, secure: Bool) -> UInt16? {
        guard !secure, type == .keyDown || type == .flagsChanged,
              let key = UInt16(exactly: event.getIntegerValueField(.keyboardEventKeycode)) else { return nil }
        if type == .keyDown { return key }

        let flags = event.flags
        let (side, pair, combined): (UInt64, UInt64, CGEventFlags)
        // Quartz's IOKit side bits distinguish releasing one modifier while the other stays down.
        switch Int(key) {
        case kVK_Shift:        (side, pair, combined) = (0x02, 0x06, .maskShift)
        case kVK_RightShift:   (side, pair, combined) = (0x04, 0x06, .maskShift)
        case kVK_Control:      (side, pair, combined) = (0x01, 0x2001, .maskControl)
        case kVK_RightControl: (side, pair, combined) = (0x2000, 0x2001, .maskControl)
        case kVK_Option:       (side, pair, combined) = (0x20, 0x60, .maskAlternate)
        case kVK_RightOption:  (side, pair, combined) = (0x40, 0x60, .maskAlternate)
        case kVK_Command:      (side, pair, combined) = (0x08, 0x18, .maskCommand)
        case kVK_RightCommand: (side, pair, combined) = (0x10, 0x18, .maskCommand)
        case kVK_CapsLock:      return key
        case kVK_Function:      return flags.contains(.maskSecondaryFn) ? key : nil
        default:                return nil
        }
        let pressed = flags.rawValue & pair != 0 ? flags.rawValue & side != 0 : flags.contains(combined)
        return pressed ? key : nil
    }
}
