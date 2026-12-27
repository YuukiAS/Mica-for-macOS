import AppKit
import CoreGraphics
import Carbon.HIToolbox
import MicaCore
import os

// One serial event source owns each pipeline. A nested event must pass
// through, even if a key pair is already being submitted.
final class WheelPipeline {
    private var policy = CtrlWheelPolicyEngine()
    private var handling = false
    private(set) var active = true

    func stop() { active = false }
    func reset() { if !handling { policy.resetGesture() } }

    func submit<Key>(_ request: CtrlWheelOutputRequest, make: (CGKeyCode, Bool, CGEventFlags) -> Key?,
                     send: (Key, Int32) -> Void) -> Bool {
        // Posting has no acknowledgement. Prepare both events first and,
        // once started, always submit the matching key-up exactly once.
        let code = CGKeyCode(request.keyIntent.key == .equal ? kVK_ANSI_Equal : kVK_ANSI_Minus)
        guard let down = make(code, true, .maskCommand),
              let up = make(code, false, .maskCommand), active else { return false }
        send(down, request.processIdentifier)
        send(up, request.processIdentifier)
        return true
    }

    // True means consume. Only successfully submitted zoom requests earn
    // a cooldown. Keep earlier successful cooldowns across a rejected packet.
    func handle(_ sample: CtrlWheelSample, inverted: Bool = false, destination: Int64 = 0,
                current: () -> (Bool, Int32, String?), post: (CtrlWheelOutputRequest) -> Bool) -> Bool {
        guard active, !handling else { return false }
        guard destination <= 0 || destination == Int64(sample.processIdentifier) else {
            reset()
            return false
        }
        handling = true
        defer { handling = false }
        var packet = sample
        packet.vertical = CtrlWheelPolicyEngine.physicalVertical(sample.vertical, inverted: inverted)
        let before = policy
        switch policy.decide(packet) {
        case .passThrough: return false
        case .consume: return true
        case .requestZoom(let request):
            let (control, pid, bundle) = current()
            guard active, request.isStillValid(controlActive: control, frontmostProcessIdentifier: pid,
                                               frontmostBundleIdentifier: bundle), post(request) else {
                policy = before
                policy.resetGesture()
                return false
            }
            return true
        }
    }
}

// The private run loop owns the CG port and gesture state. The main actor
// publishes frontmost identity only, never an AX query or a file operation.
private final class WheelLoop: @unchecked Sendable {
    struct Focus: Sendable {
        var pid: Int32 = 0
        var bundle: String?
    }
    let focus = OSAllocatedUnfairLock(initialState: Focus())
    private let loop = OSAllocatedUnfairLock<CFRunLoop?>(uncheckedState: nil)
    private var tap: CFMachPort?
    private let pipeline = WheelPipeline()
    private var keyboard: CGEventSource?
    private let interrupted: Callback

    init(interrupted: @escaping Callback) { self.interrupted = interrupted }

    func launch() async throws {
        let ready: Bool = await withCheckedContinuation { continuation in
            Thread.detachNewThread { [self] in
                guard let keys = CGEventSource(stateID: .privateState),
                      let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                        options: .defaultTap, eventsOfInterest: 1 << CGEventType.scrollWheel.rawValue,
                        callback: Self.callback, userInfo: Unmanaged.passUnretained(self).toOpaque()),
                      let source = CFMachPortCreateRunLoopSource(nil, port, 0)
                else { continuation.resume(returning: false); return }
                defer { CFMachPortInvalidate(port) }
                keyboard = keys
                tap = port
                let runLoop = CFRunLoopGetCurrent()!
                CFRunLoopAddSource(runLoop, source, .commonModes)
                defer { CFRunLoopRemoveSource(runLoop, source, .commonModes) }
                CGEvent.tapEnable(tap: port, enable: true)
                guard CGEvent.tapIsEnabled(tap: port) else { continuation.resume(returning: false); return }
                loop.withLockUnchecked { $0 = runLoop }
                continuation.resume(returning: true)
                CFRunLoopRun()
                CGEvent.tapEnable(tap: port, enable: false)
                tap = nil
                loop.withLockUnchecked { $0 = nil }
            }
        }
        guard ready else { throw BackendError.unavailable }
    }

    func cancel() async {
        focus.withLock { $0 = Focus() }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            loop.withLockUnchecked { current in
                guard let current else { done.resume(); return }
                CFRunLoopPerformBlock(current, CFRunLoopMode.commonModes.rawValue) { [self] in
                    pipeline.stop()
                    if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
                    CFRunLoopStop(CFRunLoopGetCurrent())
                    done.resume()
                }
                CFRunLoopWakeUp(current)
            }
        }
    }

    private static let callback: CGEventTapCallBack = { _, type, event, info in
        guard let info else { return Unmanaged.passUnretained(event) }
        let owner = Unmanaged<WheelLoop>.fromOpaque(info).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if owner.pipeline.active {
                owner.pipeline.stop()
                Task { @MainActor in owner.interrupted() }
            }
        } else if type == .scrollWheel, autoreleasepool(invoking: { owner.consume(event) }) { return nil }
        return Unmanaged.passUnretained(event)
    }

    private func consume(_ event: CGEvent) -> Bool {
        let control = { CGEventSource.flagsState(.combinedSessionState).contains(.maskControl) }
        let app = focus.withLock { $0 }
        let destination = event.getIntegerValueField(.eventTargetUnixProcessID)
        guard control(), let wheel = NSEvent(cgEvent: event), let keyboard else { pipeline.reset(); return false }
        let sample = CtrlWheelSample(bundleIdentifier: app.bundle, processIdentifier: app.pid, controlActive: true,
            vertical: Double(wheel.scrollingDeltaY),
            horizontal: Double(wheel.scrollingDeltaX), momentum: !wheel.momentumPhase.isEmpty,
            endOfGesture: !wheel.phase.intersection([.ended, .cancelled, .mayBegin]).isEmpty,
            precise: wheel.hasPreciseScrollingDeltas, time: ProcessInfo.processInfo.systemUptime)
        return pipeline.handle(sample, inverted: wheel.isDirectionInvertedFromDevice, destination: destination,
                               current: { [focus] in
            let latest = focus.withLock { $0 }
            return (control(), latest.pid, latest.bundle)
        }) { request in
            pipeline.submit(request, make: { code, down, flags in
                let event = CGEvent(keyboardEventSource: keyboard, virtualKey: code, keyDown: down)
                event?.flags = flags
                return event
            }, send: { $0.postToPid($1) })
        }
    }
}

@MainActor
protocol WheelPort: AnyObject {
    var canPost: Bool { get }
    func start(interrupted: @escaping Callback) async throws
    func stop() async
}

// Route tap failures back through the same permission checks as startup.
// No system permission calls or backend waits on the event thread.
@MainActor
final class MacWheel: FeatureService {
    private let port: any WheelPort
    private var session = UUID()
    private(set) var interrupted = false
    var canPost: Bool { port.canPost }

    init(_ port: any WheelPort = SystemWheelPort()) { self.port = port }

    func start(_ preferences: MicaPreferences, report: @escaping @MainActor @Sendable (ServiceEvent) -> Void) async throws {
        let token = session
        try await port.start { [weak self] in
            guard let self, self.session == token, !self.interrupted else { return }
            self.interrupted = true
            report(.refresh)
        }
    }

    func stop() async throws {
        session = UUID()
        interrupted = false
        await port.stop()
    }
}

@MainActor
private final class SystemWheelPort: WheelPort {
    var canPost: Bool { CGPreflightPostEventAccess() }
    private var loop: WheelLoop?
    private var observation: NSKeyValueObservation?

    func start(interrupted: @escaping Callback) async throws {
        let worker = WheelLoop(interrupted: interrupted)
        observation = NSWorkspace.shared.observe(\.frontmostApplication, options: [.initial, .new]) { workspace, _ in
            let app = workspace.frontmostApplication
            worker.focus.withLock { $0 = .init(pid: app?.processIdentifier ?? 0, bundle: app?.bundleIdentifier) }
        }
        loop = worker
        try await worker.launch()
    }

    func stop() async {
        observation?.invalidate()
        observation = nil
        await loop?.cancel()
        loop = nil
    }
}
