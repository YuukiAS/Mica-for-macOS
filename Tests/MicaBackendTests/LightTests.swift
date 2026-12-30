import Foundation
import ApplicationServices
import Carbon.HIToolbox
import MicaCore
import XCTest
@testable import MicaBackend

@MainActor
private final class Windows: WindowSource {
    var key = ProcessKey(bundleIdentifier: "com.colliderli.iina", processIdentifier: 9)
    var count = 1
    var fails = false
    var watchFailures: [ProcessKey: BackendError] = [:]
    var app: Callback?
    var window: Callback?
    var ticks: [Callback] = []
    var quits: [ProcessKey] = []
    func processes() -> Set<ProcessKey> { Set(watchFailures.keys).union([key]) }
    func changes(_ notify: @escaping Callback) -> Cancel { app = notify; return { self.app = nil } }
    func watch(_ key: ProcessKey, _ notify: @escaping Callback) throws -> Cancel {
        if let failure = watchFailures[key] { throw failure }
        window = notify
        return { self.window = nil }
    }
    func snapshot(_ key: ProcessKey) throws -> AutoQuitProcessSnapshot {
        if fails { throw BackendError.invalidSnapshot }
        return .init(key: self.key, windows: (0..<count).map {
            .init(identifier: String($0), isMinimized: true)
        })
    }
    func terminate(_ key: ProcessKey) -> Bool { quits.append(key); return false }
    func schedule(_ ms: Int, _ fire: @escaping Callback) -> Cancel {
        XCTAssertEqual(ms, 600)
        ticks.append(fire)
        return { } // Deliberately still deliver cancelled callbacks.
    }
    func show(_ n: Int) { count = n; window?() }
}

@MainActor
final class LightTests: XCTestCase {
    func testWatchFailureDoesNotDisarmOtherApplications() async throws {
        let source = Windows()
        let other = ProcessKey(bundleIdentifier: "example.starting", processIdentifier: 27)
        let service = AutoQuitService(source, schedule: source.schedule)
        var prefs = MicaPreferences.defaults
        prefs.autoQuit.allowlist = [source.key.bundleIdentifier, other.bundleIdentifier]
        var events: [ServiceEvent] = []
        source.watchFailures[other] = .invalidSnapshot
        try await service.start(prefs) { events.append($0) }
        XCTAssertTrue(events.isEmpty)
        source.show(0)
        source.ticks.last?()
        XCTAssertEqual(source.quits, [source.key])
        source.watchFailures[other] = .setup(.accessibility)
        source.app?()
        XCTAssertEqual(events.count, 1)
        if case .refresh = events.last {} else { XCTFail("Expected an accessibility recheck") }
        try await service.stop()
    }

    func testDialogOptionalMinimizedAttribute() throws {
        XCTAssertFalse(try minimizedFlag(.attributeUnsupported, nil))
        XCTAssertFalse(try minimizedFlag(.noValue, nil))
        XCTAssertTrue(try minimizedFlag(.success, kCFBooleanTrue))
        XCTAssertFalse(try minimizedFlag(.success, kCFBooleanFalse))
        for failure in [AXError.cannotComplete, .invalidUIElement, .failure] {
            XCTAssertThrowsError(try minimizedFlag(failure, nil)) {
                XCTAssertEqual($0 as? BackendError, .invalidSnapshot)
            }
        }
        XCTAssertThrowsError(try minimizedFlag(.success, nil))
        XCTAssertThrowsError(try minimizedFlag(.apiDisabled, nil)) {
            XCTAssertEqual($0 as? BackendError, .setup(.accessibility))
        }
    }

    func testOtherListEditsPreserveDeadlineButReenrollmentRejectsOldObserver() async throws {
        let source = Windows(), setup = FakeSetup()
        setup.grants = [.accessibility]
        let app = makeBackend(FaultStore(), setup, quit: AutoQuitService(source, schedule: source.schedule))
        let id = source.key.bundleIdentifier
        try await app.send(.start)
        try await app.send(.change(.module(.autoQuit, true)))
        try await app.send(.change(.add(id)))
        let old = try XCTUnwrap(source.window)
        source.show(0)
        let first = try XCTUnwrap(source.ticks.first)
        let other = "example.other"
        try await app.send(.change(.add(other)))
        try await app.send(.change(.exclude(other, true)))
        try await app.send(.change(.remove(other)))
        XCTAssertEqual(source.ticks.count, 1)
        first()
        XCTAssertEqual(source.quits, [source.key])

        // Re-adding the same PID must not revive the old registration.
        try await app.send(.change(.exclude(id, true)))
        XCTAssertNil(source.window)
        try await app.send(.change(.exclude(id, false)))
        source.count = 1
        old()
        source.show(0)
        XCTAssertEqual(source.ticks.count, 1)
        source.show(1)
        source.show(0)
        XCTAssertEqual(source.ticks.count, 2)
        let last = try XCTUnwrap(source.ticks.last)
        try await app.send(.change(.remove(id)))
        last()
        XCTAssertEqual(source.quits, [source.key])
        try await app.send(.shutdown)
    }

    func testRearmOldTimerPidAndRefusedQuit() async throws {
        let source = Windows(), setup = FakeSetup()
        setup.grants = [.accessibility]
        let app = makeBackend(FaultStore(), setup, quit: AutoQuitService(source, schedule: source.schedule))
        try await app.send(.start)
        try await app.send(.change(.module(.autoQuit, true)))
        let id = source.key.bundleIdentifier
        try await app.send(.change(.add(id)))
        source.show(0)
        source.show(0)
        source.show(1)
        source.show(0)
        XCTAssertEqual(source.ticks.count, 2)
        source.ticks[0]()
        XCTAssertTrue(source.quits.isEmpty)
        source.fails = true
        source.ticks[1]()
        source.fails = false
        source.show(0)
        XCTAssertTrue(source.quits.isEmpty)
        source.show(1)
        source.show(0)
        source.key.processIdentifier += 1
        source.app?()
        source.ticks.last?()
        XCTAssertTrue(source.quits.isEmpty)
        source.show(1)
        source.show(0)
        source.ticks.last?()
        source.show(0)
        source.ticks.last?()
        XCTAssertEqual(source.quits, [source.key])
        source.show(1)
        source.show(0)
        try await app.send(.change(.exclude(id, true)))
        XCTAssertTrue(app.state.preferences.autoQuit.allowlist.contains(id))
        XCTAssertTrue(app.state.preferences.autoQuit.monitored.isEmpty)
        try await app.send(.change(.exclude(id, false)))
        source.ticks.last?()
        try await app.send(.change(.remove(id)))
        XCTAssertTrue(app.state.preferences.autoQuit.allowlist.isEmpty)
        XCTAssertEqual(source.quits.count, 1)
        try await app.send(.shutdown)
        XCTAssertNil(source.window)
        XCTAssertNil(source.app)
    }

    func testWheelKeyPairIsPreparedBeforePostingAndReentryPassesThrough() {
        let pipeline = WheelPipeline()
        let edge = CtrlWheelTarget.edge.rawValue
        let sample = CtrlWheelSample(bundleIdentifier: edge, processIdentifier: 12, controlActive: true,
            vertical: -1, horizontal: 0, momentum: false, endOfGesture: false, precise: false, time: 1)
        let current: () -> (Bool, Int32, String?) = { (true, 12, edge) }
        var posted = [Bool]()
        for missing in [true, false] {
            XCTAssertFalse(pipeline.handle(sample, current: current) { request in
                pipeline.submit(request, make: { _, down, _ in down == missing ? nil : down },
                                send: { down, _ in posted.append(down) })
            })
        }
        XCTAssertTrue(posted.isEmpty)
        XCTAssertTrue(pipeline.handle(sample, current: current) { request in
            pipeline.submit(request, make: { code, down, flags in
                XCTAssertEqual(code, CGKeyCode(kVK_ANSI_Minus))
                XCTAssertEqual(flags, .maskCommand)
                return down
            }) { down, pid in
                XCTAssertEqual(pid, 12)
                posted.append(down)
                if down {
                    XCTAssertFalse(pipeline.handle(sample, current: current) { _ in XCTFail(); return true })
                    pipeline.stop()
                }
            }
        })
        XCTAssertEqual(posted, [true, false])
        XCTAssertFalse(pipeline.handle(sample, current: current) { _ in XCTFail(); return true })
    }

    func testRejectedWheelOutputDoesNotThrottleTheNextValidPacket() {
        let edge = CtrlWheelTarget.edge.rawValue
        let current: () -> (Bool, Int32, String?) = { (true, 12, edge) }
        for reason in ["release", "pid", "bundle", "creation"] {
            let pipeline = WheelPipeline()
            var sample = CtrlWheelSample(bundleIdentifier: edge, processIdentifier: 12, controlActive: true,
                vertical: 1, horizontal: 0, momentum: false, endOfGesture: false, precise: false, time: 1)
            let latest: (Bool, Int32, String?) = (reason != "release", reason == "pid" ? 13 : 12,
                                                 reason == "bundle" ? "other" : edge)
            XCTAssertFalse(pipeline.handle(sample, current: { latest }) { _ in
                XCTAssertEqual(reason, "creation")
                return false
            })
            var outputs = [CtrlWheelCommandKey]()
            sample.time = 1.01
            XCTAssertTrue(pipeline.handle(sample, current: current) { outputs.append($0.keyIntent.key); return true })
            XCTAssertEqual(outputs, [.equal], reason)
            sample.time = 1.02
            XCTAssertTrue(pipeline.handle(sample, current: current) { _ in XCTFail("Cooldown lost"); return true })
        }
    }

    func testOutputRequiresFreshFocusAndControl() async {
        let pipeline = WheelPipeline()
        let edge = CtrlWheelTarget.edge.rawValue
        var sample = CtrlWheelSample(bundleIdentifier: edge, processIdentifier: 12, controlActive: true,
            vertical: 6, horizontal: 0, momentum: false, endOfGesture: false, precise: true, time: 5)
        var keys: [CtrlWheelCommandKey] = []
        for latest in [(false, Int32(12), edge), (true, 13, edge), (true, 12, "other"), (true, 12, edge)] {
            sample.time += 1
            _ = pipeline.handle(sample, current: { latest }) { keys.append($0.keyIntent.key); return true }
        }
        XCTAssertEqual(keys, [.equal])
        sample.horizontal = 2
        XCTAssertFalse(pipeline.handle(sample, current: { (true, 12, edge) }, post: { _ in XCTFail(); return false }))
    }
}
