import AppKit
import Carbon
import CoreGraphics
import Darwin

enum ZoomApplication: String {
    case acrobat = "com.adobe.Acrobat.Pro"
    case edge = "com.microsoft.edgemac"

    var policy: ZoomPolicy {
        switch self {
        case .acrobat:
            ZoomPolicy(preciseThreshold: 4.5, cooldown: 0.09, quietInterval: 0.18)
        case .edge:
            ZoomPolicy(preciseThreshold: 6, cooldown: 0.10, quietInterval: 0.18)
        }
    }
}

struct ZoomPolicy {
    let preciseThreshold: Double
    let cooldown: Double
    let quietInterval: Double
}

enum Zoom: Equatable {
    case inwards, outwards

    var key: CGKeyCode {
        self == .inwards ? CGKeyCode(kVK_ANSI_Equal) : CGKeyCode(kVK_ANSI_Minus)
    }

    func events(source: CGEventSource) -> (CGEvent, CGEvent)? {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return nil }
        down.flags = .maskCommand
        up.flags = .maskCommand
        return (down, up)
    }
}

enum WheelDecision: Equatable {
    case pass, consume, zoom(Zoom)
}

struct WheelSample {
    var bundle: String?
    var pid: pid_t
    var control: Bool
    var vertical: Double
    var horizontal: Double
    var momentum: Bool
    var endOfGesture: Bool
    var precise: Bool
    var time: Double
}

struct WheelGesture {
    private var application: ZoomApplication?
    private var pid: pid_t?
    private var lastPacket: Double?
    private var lastZoom: [ZoomApplication: Double] = [:]
    private var accumulated = 0.0
    private var previousPrecise: Bool?

    mutating func resetGesture() {
        application = nil
        pid = nil
        accumulated = 0
        lastPacket = nil
        previousPrecise = nil
    }

    mutating func decide(_ sample: WheelSample) -> WheelDecision {
        guard let bundle = sample.bundle, let target = ZoomApplication(rawValue: bundle),
              sample.pid > 0, sample.control else {
            resetGesture()
            return .pass
        }
        if application != target { resetGesture() }
        guard sample.horizontal == 0, sample.vertical.isFinite else {
            resetGesture()
            return .pass
        }
        if sample.momentum || sample.endOfGesture {
            resetGesture()
            return sample.vertical == 0 ? .pass : .consume
        }
        guard sample.vertical != 0 else { return .pass }

        let policy = target.policy
        if pid != sample.pid || previousPrecise != sample.precise ||
            sample.time - (lastPacket ?? -.infinity) > policy.quietInterval ||
            (accumulated != 0 && accumulated.sign != sample.vertical.sign) {
            accumulated = 0
        }
        application = target
        pid = sample.pid
        previousPrecise = sample.precise
        lastPacket = sample.time

        guard sample.time - (lastZoom[target] ?? -.infinity) >= policy.cooldown else {
            accumulated = 0
            return .consume
        }
        accumulated += sample.vertical
        let threshold = sample.precise ? policy.preciseThreshold : 1
        guard abs(accumulated) >= threshold else { return .consume }
        let zoom: Zoom = accumulated > 0 ? .inwards : .outwards
        accumulated = 0
        lastZoom[target] = sample.time
        return .zoom(zoom)
    }
}

func physicalVertical(_ scrollDelta: Double, inverted: Bool) -> Double {
    // NSEvent reports the user's content-scroll direction. Undo that preference
    // for physical wheel direction while leaving all pass-through events alone.
    inverted ? -scrollDelta : scrollDelta
}

private final class CtrlWheelTap {
    private var port: CFMachPort?
    private var gesture = WheelGesture()
    private let keyboardSource: CGEventSource
    private var loggedZoom: Set<ZoomApplication> = []

    init?(keyboardSource: CGEventSource?) {
        guard let keyboardSource else { return nil }
        self.keyboardSource = keyboardSource
    }

    func run() {
        let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: Self.callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ), let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            print("tap-unavailable listen-preflight=\(CGPreflightListenEventAccess())")
            return
        }
        port = tap
        CGEvent.tapEnable(tap: tap, enable: true)
        guard CGEvent.tapIsEnabled(tap: tap) else {
            CFMachPortInvalidate(tap)
            print("tap-disabled")
            return
        }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        print("ready pid=\(getpid()) mode=ctrl-wheel")
        CFRunLoopRun()
        CFMachPortInvalidate(tap)
    }

    private static let callback: CGEventTapCallBack = { _, type, event, info in
        guard let info else { return Unmanaged.passUnretained(event) }
        let tap = Unmanaged<CtrlWheelTap>.fromOpaque(info).takeUnretainedValue()
        return tap.handle(type, event)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            gesture.resetGesture()
            if let port, AXIsProcessTrusted(), CGPreflightPostEventAccess() {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }
        guard type == .scrollWheel else { return Unmanaged.passUnretained(event) }
        return autoreleasepool {
            // Inspect the live keyboard state. Wheel events can lack modifier
            // flags or can be delivered after the physical key has been released.
            guard CGEventSource.flagsState(.combinedSessionState).contains(.maskControl),
                  let app = NSWorkspace.shared.frontmostApplication,
                  let bundle = app.bundleIdentifier, let target = ZoomApplication(rawValue: bundle),
                  let wheel = NSEvent(cgEvent: event) else {
                gesture.resetGesture()
                return Unmanaged.passUnretained(event)
            }

            let sample = WheelSample(
                bundle: bundle, pid: app.processIdentifier, control: true,
                vertical: physicalVertical(Double(wheel.scrollingDeltaY), inverted: wheel.isDirectionInvertedFromDevice),
                horizontal: Double(wheel.scrollingDeltaX),
                momentum: !wheel.momentumPhase.isEmpty,
                endOfGesture: !wheel.phase.intersection([.ended, .cancelled, .mayBegin]).isEmpty,
                precise: wheel.hasPreciseScrollingDeltas, time: ProcessInfo.processInfo.systemUptime
            )
            switch gesture.decide(sample) {
            case .pass:
                return Unmanaged.passUnretained(event)
            case .consume:
                return nil
            case .zoom(let direction):
                guard CGEventSource.flagsState(.combinedSessionState).contains(.maskControl),
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == sample.pid,
                      let (down, up) = direction.events(source: keyboardSource) else {
                    gesture.resetGesture()
                    return Unmanaged.passUnretained(event)
                }
                down.postToPid(sample.pid)
                up.postToPid(sample.pid)
                if loggedZoom.insert(target).inserted {
                    print("first-zoom-dispatched bundle=\(bundle)")
                }
                return nil
            }
        }
    }
}

#if !TESTING
@main
enum CtrlWheel {
    static func main() {
        setlinebuf(stdout)
        // Reuse the old path to exclude an instance of the pre-migration helper.
        let lockPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/AcrobatCtrlWheel/instance.lock").path
        let lock = open(lockPath, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock != -1 else {
            print("lock-unavailable")
            return
        }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            print("already-running")
            return
        }

        guard AXIsProcessTrusted() && CGPreflightPostEventAccess() else {
            print("accessibility-required")
            return
        }
        guard let tap = CtrlWheelTap(keyboardSource: CGEventSource(stateID: .privateState)) else {
            print("keyboard-source-unavailable")
            return
        }
        tap.run()
    }
}
#endif
