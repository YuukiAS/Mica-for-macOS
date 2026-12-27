import AppKit
import ApplicationServices
import MicaCore

typealias ProcessKey = AutoQuitProcessKey

@MainActor
protocol WindowSource {
    func processes() -> Set<ProcessKey>
    func changes(_ notify: @escaping Callback) -> Cancel
    func watch(_ key: ProcessKey, _ notify: @escaping Callback) throws -> Cancel
    func snapshot(_ key: ProcessKey) throws -> AutoQuitProcessSnapshot
    func terminate(_ key: ProcessKey) -> Bool
}

@MainActor
final class AutoQuitService: FeatureService {
    typealias Schedule = @MainActor (Int, @escaping Callback) -> Cancel
    private let source: any WindowSource
    private let schedule: Schedule
    private var machine = AutoQuitStateMachine()
    private var workspace: Cancel?
    private var observers: [ProcessKey: (id: UUID, cancel: Cancel)] = [:]
    private var timers: [ProcessKey: Cancel] = [:]
    private var tickets: [ProcessKey: UUID] = [:]
    private var session = UUID()
    private var report: (@MainActor @Sendable (ServiceEvent) -> Void)?

    init(_ source: any WindowSource, schedule: @escaping Schedule) {
        self.source = source
        self.schedule = schedule
    }

    func start(_ preferences: MicaPreferences, report: @escaping @MainActor @Sendable (ServiceEvent) -> Void) async throws {
        self.report = report
        machine = AutoQuitStateMachine(isEnabled: true, allowlist: preferences.autoQuit.monitored)
        let id = session
        workspace = source.changes { [weak self] in
            guard let self, id == self.session else { return }
            self.sync()
        }
        sync()
    }

    func stop() async throws {
        session = UUID()
        workspace?()
        workspace = nil
        for cancel in timers.values { cancel() }
        let removed = observers
        observers.removeAll()
        for observer in removed.values { observer.cancel() }
        timers.removeAll()
        tickets.removeAll()
        _ = machine.setEnabled(false)
        report = nil
    }

    func updateMonitored(_ ids: Set<String>) {
        guard ids != machine.allowlist else { return }
        // sync detaches removed processes and cancels their scheduled checks.
        // Preserve the window history and deadline of every retained process.
        _ = machine.updateAllowlist(ids)
        sync(refreshExisting: false)
    }

    private func sync(refreshExisting: Bool = true) {
        let keys = source.processes().filter { machine.allowlist.contains($0.bundleIdentifier) }
        for key in Array(observers.keys) where !keys.contains(key) {
            observers.removeValue(forKey: key)?.cancel()
            invalidate(key)
        }
        for key in keys {
            if observers[key] != nil {
                if !refreshExisting { continue }
            } else {
                // Excluding and resuming the same PID creates a new watch
                // within this service session. Ignore the previous callback.
                let id = UUID()
                do {
                    let cancel = try source.watch(key) { [weak self] in
                        guard let self, self.observers[key]?.id == id else { return }
                        self.observe(key)
                    }
                    observers[key] = (id, cancel)
                } catch BackendError.setup(.accessibility) {
                    report?(.refresh)
                    return
                } catch {
                    // The process may still be starting or already gone. Retry
                    // on the next workspace change without losing other watches.
                    invalidate(key)
                    continue
                }
            }
            observe(key)
        }
    }

    private func invalidate(_ key: ProcessKey) {
        timers.removeValue(forKey: key)?()
        tickets[key] = nil
        _ = machine.processExited(key)
    }

    private func observe(_ key: ProcessKey, recheck: Bool = false) {
        do {
            let snapshot = try source.snapshot(key)
            guard snapshot.key == key else { invalidate(key); return }
            let actions = recheck ? machine.recheck(snapshot) : machine.windowSnapshotChanged(snapshot)
            for action in actions {
                switch action {
                case .scheduleRecheck(_, let ms):
                    let ticket = UUID()
                    tickets[key] = ticket
                    timers[key] = schedule(ms) { [weak self] in
                        guard let self, self.tickets[key] == ticket else { return }
                        self.tickets[key] = nil
                        self.timers[key] = nil
                        self.observe(key, recheck: true)
                    }
                case .cancelRecheck(let old), .clear(let old):
                    timers.removeValue(forKey: old)?()
                    tickets[old] = nil
                case .requestTerminate:
                    // Whether refused or accepted, wait for a real window before rearming.
                    if !source.terminate(key) { invalidate(key) }
                case .attach: break
                }
            }
        } catch {
            invalidate(key)
            if let failure = error as? BackendError, failure == .setup(.accessibility) { report?(.refresh) }
        }
    }
}

func minimizedFlag(_ status: AXError, _ value: CFTypeRef?) throws -> Bool {
    switch status {
    case .attributeUnsupported, .noValue:
        // A dialog can omit this attribute and still counts as a real window.
        return false
    case .success:
        guard let flag = value as? Bool else { throw BackendError.invalidSnapshot }
        return flag
    case .apiDisabled: throw BackendError.setup(.accessibility)
    default: throw BackendError.invalidSnapshot
    }
}

@MainActor
private final class ApplicationWindows {
    let app: NSRunningApplication
    let element: AXUIElement
    let notify: Callback
    var observer: AXObserver?
    var windows: [AXUIElement] = []

    init(_ app: NSRunningApplication, notify: @escaping Callback) throws {
        self.app = app
        self.notify = notify
        element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.2)
        var handle: AXObserver?
        let result = AXObserverCreate(app.processIdentifier, { _, _, _, pointer in
            guard let pointer else { return }
            MainActor.assumeIsolated {
                let owner = Unmanaged<ApplicationWindows>.fromOpaque(pointer).takeUnretainedValue()
                owner.notify()
            }
        }, &handle)
        if result == .apiDisabled { throw BackendError.setup(.accessibility) }
        guard result == .success, let handle else { throw BackendError.invalidSnapshot }
        observer = handle
        try listen(element, kAXWindowCreatedNotification)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(handle), .commonModes)
    }

    func detach() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil
        windows = []
    }

    func listen(_ target: AXUIElement, _ notification: String) throws {
        guard let observer else { throw BackendError.invalidSnapshot }
        let result = AXObserverAddNotification(observer, target, notification as CFString, Unmanaged.passUnretained(self).toOpaque())
        if result == .apiDisabled { throw BackendError.setup(.accessibility) }
        guard result == .success || result == .notificationAlreadyRegistered else { throw BackendError.invalidSnapshot }
    }

    func read(_ target: AXUIElement, _ attribute: String) throws -> CFTypeRef {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(target, attribute as CFString, &value) == .success,
              let value else { throw BackendError.invalidSnapshot }
        return value
    }

    func snapshot(_ key: ProcessKey) throws -> AutoQuitProcessSnapshot {
        guard AXIsProcessTrusted() else { throw BackendError.setup(.accessibility) }
        guard !app.isHidden, !app.isTerminated,
              let all = try read(element, kAXWindowsAttribute) as? [AXUIElement] else {
            throw BackendError.invalidSnapshot
        }
        var result: [AutoQuitWindowSnapshot] = []
        for (index, window) in all.enumerated() {
            guard let subrole = try read(window, kAXSubroleAttribute) as? String else { throw BackendError.invalidSnapshot }
            if !windows.contains(where: { CFEqual($0, window) }) { try listen(window, kAXUIElementDestroyedNotification) }
            guard [kAXStandardWindowSubrole, kAXDialogSubrole].contains(subrole) else {
                // An unclassified panel may be a save dialog. Never treat it as zero windows.
                throw BackendError.invalidSnapshot
            }
            var value: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value)
            let minimized = try minimizedFlag(status, value)
            result.append(.init(identifier: String(index), isMinimized: minimized))
        }
        windows = all
        return .init(key: key, windows: result)
    }
}

@MainActor
final class MacWindows: WindowSource {
    private var watches: [ProcessKey: ApplicationWindows] = [:]

    func processes() -> Set<ProcessKey> {
        Set(NSWorkspace.shared.runningApplications.compactMap { app in
            guard let bundle = app.bundleIdentifier, !app.isTerminated else { return nil }
            return ProcessKey(bundleIdentifier: bundle, processIdentifier: app.processIdentifier)
        })
    }

    func changes(_ notify: @escaping Callback) -> Cancel {
        let center = NSWorkspace.shared.notificationCenter
        let names = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                     NSWorkspace.activeSpaceDidChangeNotification]
        let tokens = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { notify() }
            }
        }
        return { for token in tokens { center.removeObserver(token) } }
    }

    func watch(_ key: ProcessKey, _ notify: @escaping Callback) throws -> Cancel {
        guard let app = NSRunningApplication(processIdentifier: key.processIdentifier),
              app.bundleIdentifier == key.bundleIdentifier else { throw BackendError.invalidSnapshot }
        let handle = try ApplicationWindows(app, notify: notify)
        watches[key] = handle
        return { [weak self] in handle.detach(); self?.watches[key] = nil }
    }

    func snapshot(_ key: ProcessKey) throws -> AutoQuitProcessSnapshot {
        guard let handle = watches[key] else { throw BackendError.invalidSnapshot }
        return try handle.snapshot(key)
    }

    func terminate(_ key: ProcessKey) -> Bool {
        guard let app = watches[key]?.app, !app.isTerminated, !app.isHidden,
              app.bundleIdentifier == key.bundleIdentifier, AXIsProcessTrusted() else { return false }
        return app.terminate()
    }

    static func after(_ ms: Int, _ notify: @escaping Callback) -> Cancel {
        let task = Task {
            do { try await Task.sleep(for: .milliseconds(ms)) } catch { return }
            if !Task.isCancelled { notify() }
        }
        return { task.cancel() }
    }
}
