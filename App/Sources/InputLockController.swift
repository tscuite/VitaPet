import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import IOKit.pwr_mgt
import LocalAuthentication
import Localization

/// A local input guard. A clear shield keeps the desktop visible and stops hover events from
/// reaching the windows under it. macOS owns all authentication UI and password entry.
@MainActor
final class InputLockController {
    var onActiveChanged: ((Bool) -> Void)?

    enum InputAction {
        case passThrough, swallow, checkPetClick
    }

    private let petNameForWindow: @MainActor (Int) -> String?
    private var liveTap: CFMachPort?
    private var source: CFRunLoopSource?
    private var shieldWindows: [NSWindow] = []
    private var screenObserver: NSObjectProtocol?
    private var lockTimer: Timer?
    private var lastActivityRefresh: ContinuousClock.Instant?
    private var activityAssertion = IOPMAssertionID(kIOPMNullAssertionID)
    private var authentication: (id: UUID, context: LAContext, agent: NSRunningApplication?)?
    private var guardStartedAt: ContinuousClock.Instant?
    private var isLocked: Bool { guardStartedAt != nil }

    // Only bound the power assertion, not the guard. Six hours is the longest stretch the
    // keyboard and mouse are expected to stay blocked with the Mac kept awake.
    static let activityLimit: Duration = .seconds(6 * 60 * 60)

    private static let shieldLevel = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
    private static let authenticationShieldLevel = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)

    init(petNameForWindow: @escaping @MainActor (Int) -> String?) {
        self.petNameForWindow = petNameForWindow
    }

    var hasAccessibilityAccess: Bool { AXIsProcessTrusted() }

    func lock() {
        guard !isLocked, hasAccessibilityAccess, installTap() else { return }

        guardStartedAt = ContinuousClock.now
        installShields(on: NSScreen.screens)
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isLocked else { return }
                self.installShields(on: NSScreen.screens)
            }
        }
        onActiveChanged?(true)

        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkLock() }
        }
        RunLoop.main.add(timer, forMode: .common)
        lockTimer = timer
        checkLock()
    }

    isolated deinit {
        unlock()
    }

    private func unlock() {
        guard isLocked else { return }
        guardStartedAt = nil
        lockTimer?.invalidate()
        lockTimer = nil
        releaseActivityAssertion()
        lastActivityRefresh = nil
        cancelAuthentication()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        screenObserver = nil
        shieldWindows.forEach { $0.orderOut(nil) }
        shieldWindows.removeAll()
        invalidateTap()
        onActiveChanged?(false)
    }

    private func checkLock() {
        guard let guardStartedAt else { return }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        if Self.systemReportsLocked(session) {
            unlock()
            return
        }

        if let attempt = authentication,
           attempt.agent == nil || attempt.agent?.isTerminated == true {
            authentication?.agent = Self.authenticationAgent()
            // A vanished prompt must not leave the guard unable to offer another one.
            if authentication?.agent == nil { cancelAuthentication() }
        }

        // Recover the tap after sleep, but don't keep an unguarded desktop awake.
        guard session?[kCGSessionOnConsoleKey as String] as? Bool == true else {
            releaseActivityAssertion()
            return
        }
        guard installTap() else {
            // Permission revoked or the tap cannot be rebuilt: end the guard instead of claiming
            // to block input while the desktop is reachable.
            unlock()
            return
        }
        refreshActivity(until: guardStartedAt + Self.activityLimit)
    }

    static func activityLease(remaining: Duration, sinceLastRefresh: Duration?) -> TimeInterval? {
        guard remaining >= .seconds(1), sinceLastRefresh.map({ $0 >= .seconds(30) }) ?? true else { return nil }
        // A stuck app must not hold the default, potentially hours-long power assertion.
        return TimeInterval(min(60, remaining.components.seconds))
    }

    private func refreshActivity(until deadline: ContinuousClock.Instant) {
        let now = ContinuousClock.now
        guard now < deadline else {
            releaseActivityAssertion()
            return
        }
        guard let lease = Self.activityLease(
            remaining: now.duration(to: deadline), sinceLastRefresh: lastActivityRefresh?.duration(to: now)
        ) else { return }
        lastActivityRefresh = now

        let display = CGMainDisplayID()
        guard CGDisplayIsActive(display) != 0, CGDisplayIsAsleep(display) == 0 else {
            releaseActivityAssertion()
            return
        }

        // Hold the display awake without generating input: loginwindow only skips its idle screen
        // saver while a display-sleep assertion is up, so declaring user activity alone still locks.
        if activityAssertion == kIOPMNullAssertionID {
            let created = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "VitaPet keyboard and mouse guard" as CFString,
                &activityAssertion
            )
            guard created == kIOReturnSuccess else {
                activityAssertion = IOPMAssertionID(kIOPMNullAssertionID)
                NSLog("[VitaPet] Could not keep the Mac awake during input lock: %d", created)
                return
            }
        }
        // Re-arm the level too: a lease that lapsed while the app was stalled leaves the assertion
        // turned off, and re-arming only the timeout is not a documented restore.
        let armed = IOPMAssertionSetProperty(
            activityAssertion, kIOPMAssertionLevelKey as CFString, NSNumber(value: kIOPMAssertionLevelOn)
        )
        let leased = IOPMAssertionSetProperty(
            activityAssertion, kIOPMAssertionTimeoutKey as CFString, NSNumber(value: lease)
        )
        let result = armed == kIOReturnSuccess ? leased : armed
        if result != kIOReturnSuccess {
            releaseActivityAssertion()
            NSLog("[VitaPet] Could not keep the Mac awake during input lock: %d", result)
        }
    }

    private func releaseActivityAssertion() {
        guard activityAssertion != kIOPMNullAssertionID else { return }
        IOPMAssertionRelease(activityAssertion)
        activityAssertion = IOPMAssertionID(kIOPMNullAssertionID)
    }

    // shortcut: the session key is not documented. If it is absent, retain the guard rather than
    // trusting a lock notification; switch to a supported system signal if Apple provides one.
    static func systemReportsLocked(_ session: [String: Any]?) -> Bool {
        session?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    private func installTap() -> Bool {
        if let liveTap, CFMachPortIsValid(liveTap) {
            if CGEvent.tapIsEnabled(tap: liveTap) { return true }
            CGEvent.tapEnable(tap: liveTap, enable: true)
            if CGEvent.tapIsEnabled(tap: liveTap) { return true }
        }
        invalidateTap()
        guard let created = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(UInt64.max),
            callback: { _, type, event, context in
                guard let context else { return nil }
                let swallow = MainActor.assumeIsolated {
                    Unmanaged<InputLockController>.fromOpaque(context)
                        .takeUnretainedValue().shouldSwallow(type, event: event)
                }
                return swallow ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0) else {
            return false
        }
        liveTap = created
        source = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        guard CGEvent.tapIsEnabled(tap: created) else {
            invalidateTap()
            return false
        }
        return true
    }

    private func invalidateTap() {
        if let source {
            CFRunLoopSourceInvalidate(source)
        }
        if let liveTap {
            CFMachPortInvalidate(liveTap)
        }
        source = nil
        liveTap = nil
    }

    static func isSystemLockShortcut(_ event: CGEvent) -> Bool {
        let modifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]
        return (event.type == .keyDown || event.type == .keyUp)
            && event.flags.intersection(modifiers) == [.maskCommand, .maskControl]
            && event.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_Q
    }

    // The guard's tap runs before the prompt's, so the prompt gets input only while it is the
    // active app. The clear shields stay below it and still absorb pointer movement.
    static func passesToAuthentication(_ event: CGEvent, agentActive: Bool) -> Bool {
        agentActive && !isSystemLockShortcut(event)
    }

    private static func authenticationAgent() -> NSRunningApplication? {
        // shortcut: trust the system-volume executable, not the bundle name alone. If macOS moves
        // the prompt to another host, leave its input blocked until the new host is verified.
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.LocalAuthentication.UIAgent").first {
            !$0.isTerminated && $0.executableURL?.path ==
                "/System/Library/Frameworks/LocalAuthentication.framework/Support/coreautha.bundle/Contents/MacOS/coreautha"
        }
    }

    static func inputAction(for event: CGEvent) -> InputAction {
        switch event.type {
        case .mouseMoved:
            // Let the cursor travel to the pet. The clear shield is the window under it.
            return .passThrough
        case .leftMouseDown:
            return .checkPetClick
        case .keyDown, .keyUp:
            return isSystemLockShortcut(event) ? .passThrough : .swallow
        default:
            return .swallow
        }
    }

    static func frontWindow(at point: CGPoint, ignoring shields: [NSWindow]) -> Int {
        var number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        while number > 0, shields.contains(where: { $0.windowNumber == number }) {
            number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: number)
        }
        return number
    }

    func petName(at point: CGPoint) -> String? {
        let windowNumber = Self.frontWindow(at: point, ignoring: shieldWindows)
        return windowNumber > 0 ? petNameForWindow(windowNumber) : nil
    }

    private func shouldSwallow(_ type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let liveTap {
                CGEvent.tapEnable(tap: liveTap, enable: true)
            }
            return true
        }
        if let authentication,
           Self.passesToAuthentication(event, agentActive: authentication.agent?.isActive == true) {
            return false
        }
        switch Self.inputAction(for: event) {
        case .passThrough:
            return false
        case .swallow:
            return true
        case .checkPetClick:
            guard let guardStartedAt, authentication == nil else { return true }
            // Look up the frontmost window outside the tap callback; never deliver the click.
            let point = event.unflippedLocation
            DispatchQueue.main.async { [weak self] in
                guard let self, self.guardStartedAt == guardStartedAt,
                      let pet = self.petName(at: point) else { return }
                self.armAuthentication(petName: pet)
            }
            return true
        }
    }

    private func cancelAuthentication() {
        guard let attempt = authentication else { return }
        authentication = nil
        shieldWindows.forEach { $0.level = Self.shieldLevel }
        attempt.context.invalidate()
    }

    // The system prefixes its own app name, so only the reason names the pet.
    static func unlockReason(petName: String) -> String {
        String(format: L10n.tr("screen_lock.reason"), petName)
    }

    private func armAuthentication(petName: String) {
        guard isLocked, authentication == nil,
              !Self.systemReportsLocked(CGSessionCopyCurrentDictionary() as? [String: Any]) else { return }
        let context = LAContext()
        context.localizedCancelTitle = L10n.tr("screen_lock.keep_locked")
        context.touchIDAuthenticationAllowableReuseDuration = 0
        let policy = LAPolicy.deviceOwnerAuthentication
        var policyError: NSError?
        guard context.canEvaluatePolicy(policy, error: &policyError) else {
            // A click that cannot prompt must leave a trace; the guard stays locked either way.
            NSLog("[VitaPet] Cannot start authentication: %@", policyError?.localizedDescription ?? "unavailable")
            return
        }

        let attemptID = UUID()
        authentication = (attemptID, context, Self.authenticationAgent())
        // Keep the shields under the native prompt instead of on top of it.
        shieldWindows.forEach { $0.level = Self.authenticationShieldLevel }
        context.evaluatePolicy(policy, localizedReason: Self.unlockReason(petName: petName)) { [weak self] success, _ in
            Task { @MainActor in
                guard let self, self.authentication?.id == attemptID else { return }
                if success { self.unlock() } else { self.cancelAuthentication() }
            }
        }
    }

    static func makeShield(frame: NSRect) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.setFrame(frame, display: false)
        window.level = shieldLevel
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = false
        window.hasShadow = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return window
    }

    private func installShields(on screens: [NSScreen]) {
        guard !screens.isEmpty else { return }
        shieldWindows.forEach { $0.orderOut(nil) }
        shieldWindows = screens.map { screen in
            let window = Self.makeShield(frame: screen.frame)
            window.level = authentication == nil ? Self.shieldLevel : Self.authenticationShieldLevel
            window.orderFrontRegardless()
            return window
        }
    }
}
