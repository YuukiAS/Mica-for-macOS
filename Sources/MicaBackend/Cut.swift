// Event handling adapted from YuukiAS/ClickMate ad73e615. See legacy/clickmate-core/LICENSE.
import AppKit
import ApplicationServices
import MicaCore

@MainActor
protocol CutIO: AnyObject {
    var ready: Bool { get }
    var count: Int { get }
    var urls: [URL] { get }
    func install(_ handle: @escaping (KeyboardShortcut) -> Bool, failure: @escaping Callback) throws -> Cancel
    func post(move: Bool) throws
}

@MainActor
final class CutService: FeatureService {
    private let io: any CutIO
    private let schedule: AutoQuitService.Schedule
    private let now: () -> Duration
    private var cut = FinderCutSession()
    private var generation = UUID()
    private var ticket = UUID()
    private var listener: Cancel?
    private var timer: Cancel?
    private var report: (@MainActor @Sendable (ServiceEvent) -> Void)?
    var running: Bool { listener != nil }

    init(_ io: any CutIO, schedule: @escaping AutoQuitService.Schedule, now: @escaping () -> Duration) {
        self.io = io
        self.schedule = schedule
        self.now = now
    }

    func start(_ preferences: MicaPreferences, report: @escaping @MainActor @Sendable (ServiceEvent) -> Void) async throws {
        let key = preferences.clickMate.finderCutShortcut
        let shortcut = KeyboardShortcut(keyCode: key.keyCode, modifiers: .init(rawValue: key.modifiers.rawValue))
        guard shortcut.isValid, shortcut != .commandC, shortcut != .commandV else { throw BackendError.shortcutConflict }
        let current = generation
        self.report = report
        listener = try io.install({ [weak self] input in
            guard let self, current == self.generation else { return false }
            if input == .commandC { self.clear(); return false }
            do {
                if input == .commandV {
                    self.cut.observePasteboard(changeCount: self.io.count)
                    guard self.cut.canMove(pasteboardChangeCount: self.io.count), self.io.ready else { return false }
                    try self.io.post(move: true)
                    self.clear()
                    return true
                }
                guard input == shortcut, self.io.ready else { return false }
                try self.begin(nil)
                return true
            } catch {
                // Focus can change after the first readiness check. Discard the
                // selection, but let the installed listener handle the next key.
                self.clear()
                report(.notice(error as? BackendError ?? .unavailable))
                return false
            }
        }, failure: { report(.failed(.unavailable)) })
    }

    func stop() async throws {
        generation = UUID()
        listener?()
        listener = nil
        report = nil
        clear()
    }

    private func clear() {
        ticket = UUID()
        timer?()
        timer = nil
        cut.cancel()
    }

    func begin(_ expected: [URL]?) throws {
        guard running, io.ready, expected?.isEmpty != true else { throw BackendError.selection }
        clear()
        let count = io.count
        let started = now()
        try io.post(move: false)
        waitForCopy(ticket, started, count, expected)
    }

    private func waitForCopy(_ id: UUID, _ started: Duration, _ initial: Int, _ expected: [URL]?) {
        timer = schedule(20) { [weak self] in
            guard let self, id == self.ticket else { return }
            let count = self.io.count
            let urls = count == initial ? [] : self.io.urls
            guard count == self.io.count else { self.clear(); return }
            switch self.cut.observeCopy(urls: urls, expectedURLs: expected, initialChangeCount: initial,
                                        changeCount: count, elapsed: self.now() - started) {
            case .waiting: self.waitForCopy(id, started, initial, expected)
            case .ready: self.timer = nil
            case .timedOut: self.clear(); self.report?(.notice(.timeout))
            }
        }
    }
}

@MainActor
final class MacCutIO: CutIO {
    private var port: CFMachPort?
    private var handle: ((KeyboardShortcut) -> Bool)?
    private var failure: Callback?
    var ready: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
            && AXIsProcessTrusted() && isFocusedElementTextInput() == false
    }
    var count: Int { NSPasteboard.general.changeCount }
    var urls: [URL] {
        NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    func install(_ handle: @escaping (KeyboardShortcut) -> Bool, failure: @escaping Callback) throws -> Cancel {
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: Self.callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { throw BackendError.unavailable }
        port = tap
        self.handle = handle
        self.failure = failure
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        let cancel: Cancel = { [weak self] in
            CGEvent.tapEnable(tap: tap, enable: false)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFMachPortInvalidate(tap)
            self?.port = nil
            self?.handle = nil
            self?.failure = nil
        }
        guard CGEvent.tapIsEnabled(tap: tap) else { cancel(); throw BackendError.unavailable }
        return cancel
    }

    private static let callback: CGEventTapCallBack = { _, type, event, pointer in
        guard let pointer else { return Unmanaged.passUnretained(event) }
        let owner = Unmanaged<MacCutIO>.fromOpaque(pointer).takeUnretainedValue()
        let key = type == .keyDown && !FinderCutKeyEvents.isGenerated(event) ? KeyboardShortcut(event: event) : nil
        let consume = MainActor.assumeIsolated {
            if let key { return owner.handle?(key) == true }
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput, let port = owner.port {
                CGEvent.tapEnable(tap: port, enable: true)
                if !CGEvent.tapIsEnabled(tap: port) { owner.failure?() }
            }
            return false
        }
        return consume ? nil : Unmanaged.passUnretained(event)
    }

    func post(move: Bool) throws {
        guard ready else { throw BackendError.selection }
        let key = move ? KeyboardShortcut.commandV : .commandC
        let events = FinderCutKeyEvents.make(keyCode: key.keyCode, modifiers: move ? [.maskCommand, .maskAlternate] : .maskCommand)
        guard events.count == 2 else { throw BackendError.unavailable }
        for event in events { event.post(tap: FinderCutKeyEvents.postingTap) }
    }

    private func isFocusedElementTextInput() -> Bool? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedValue
        ) == .success,
              let focusedValue
        else {
            return nil
        }

        let focusedElement = focusedValue as! AXUIElement
        guard let role = accessibilityString(attribute: kAXRoleAttribute, element: focusedElement) else {
            return nil
        }
        let subrole = accessibilityString(attribute: kAXSubroleAttribute, element: focusedElement)
        return role == kAXTextFieldRole as String
            || role == kAXTextAreaRole as String
            || role == kAXComboBoxRole as String
            || subrole == kAXSearchFieldSubrole as String
    }

    private func accessibilityString(attribute: String, element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value as? String
    }
}

private extension KeyboardShortcut {
    static let commandC = KeyboardShortcut(keyCode: 8, modifiers: .command)
    static let commandV = KeyboardShortcut(keyCode: 9, modifiers: .command)

    init(event: CGEvent) {
        keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        modifiers = Modifiers(eventFlags: event.flags)
    }
}

private extension KeyboardShortcut.Modifiers {
    init(eventFlags: CGEventFlags) {
        var modifiers: KeyboardShortcut.Modifiers = []
        if eventFlags.contains(.maskCommand) { modifiers.insert(.command) }
        if eventFlags.contains(.maskControl) { modifiers.insert(.control) }
        if eventFlags.contains(.maskAlternate) { modifiers.insert(.option) }
        if eventFlags.contains(.maskShift) { modifiers.insert(.shift) }
        self = modifiers
    }
}
