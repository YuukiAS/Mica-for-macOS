import AppKit
import CoreGraphics
import Carbon.HIToolbox
import MicaCore
import os

struct WheelPipeline {
    private var policy = CtrlWheelPolicyEngine()

    mutating func reset() { policy.resetGesture() }

    // True means consume. A failed second check returns the original packet.
    mutating func handle(_ sample: CtrlWheelSample, current: () -> (Bool, Int32, String?),
                         post: (CtrlWheelOutputRequest) -> Bool) -> Bool {
        switch policy.decide(sample) {
        case .passThrough: return false
        case .consume: return true
        case .requestZoom(let request):
            let (control, pid, bundle) = current()
            guard request.isStillValid(controlActive: control, frontmostProcessIdentifier: pid,
                                       frontmostBundleIdentifier: bundle), post(request) else {
                reset()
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
    private var pipeline = WheelPipeline()
    private var keyboard: CGEventSource?
    private let report: @MainActor @Sendable (ServiceEvent) -> Void

    init(report: @escaping @MainActor @Sendable (ServiceEvent) -> Void) { self.report = report }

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
            owner.pipeline.reset()
            if let tap = owner.tap {
                CGEvent.tapEnable(tap: tap, enable: true)
                let restored = CGEvent.tapIsEnabled(tap: tap)
                Task { @MainActor in owner.report(restored ? .refresh : .failed(.unavailable)) }
            }
        } else if type == .scrollWheel, autoreleasepool(invoking: { owner.consume(event) }) { return nil }
        return Unmanaged.passUnretained(event)
    }

    private func consume(_ event: CGEvent) -> Bool {
        let control = { CGEventSource.flagsState(.combinedSessionState).contains(.maskControl) }
        let app = focus.withLock { $0 }
        let destination = event.getIntegerValueField(.eventTargetUnixProcessID)
        guard control(), destination <= 0 || destination == Int64(app.pid),
              let wheel = NSEvent(cgEvent: event), let keyboard else { pipeline.reset(); return false }
        let sample = CtrlWheelSample(bundleIdentifier: app.bundle, processIdentifier: app.pid, controlActive: true,
            vertical: CtrlWheelPolicyEngine.physicalVertical(Double(wheel.scrollingDeltaY),
                                                             inverted: wheel.isDirectionInvertedFromDevice),
            horizontal: Double(wheel.scrollingDeltaX), momentum: !wheel.momentumPhase.isEmpty,
            endOfGesture: !wheel.phase.intersection([.ended, .cancelled, .mayBegin]).isEmpty,
            precise: wheel.hasPreciseScrollingDeltas, time: ProcessInfo.processInfo.systemUptime)
        return pipeline.handle(sample, current: { [focus] in
            let latest = focus.withLock { $0 }
            return (control(), latest.pid, latest.bundle)
        }) { request in
            let code = CGKeyCode(request.keyIntent.key == .equal ? kVK_ANSI_Equal : kVK_ANSI_Minus)
            guard let down = CGEvent(keyboardEventSource: keyboard, virtualKey: code, keyDown: true),
                  let up = CGEvent(keyboardEventSource: keyboard, virtualKey: code, keyDown: false) else { return false }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.postToPid(request.processIdentifier)
            up.postToPid(request.processIdentifier)
            return true
        }
    }
}

@MainActor
final class MacWheel: FeatureService {
    private var loop: WheelLoop?
    private var observation: NSKeyValueObservation?

    func start(_ preferences: MicaPreferences, report: @escaping @MainActor @Sendable (ServiceEvent) -> Void) async throws {
        let worker = WheelLoop(report: report)
        observation = NSWorkspace.shared.observe(\.frontmostApplication, options: [.initial, .new]) { workspace, _ in
            let app = workspace.frontmostApplication
            worker.focus.withLock { $0 = .init(pid: app?.processIdentifier ?? 0, bundle: app?.bundleIdentifier) }
        }
        loop = worker
        try await worker.launch()
    }

    func stop() async throws {
        observation?.invalidate()
        observation = nil
        await loop?.cancel()
        loop = nil
    }
}
