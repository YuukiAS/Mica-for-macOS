import Foundation
import MicaCore
import XCTest
@testable import MicaBackend

@MainActor
private final class Windows: WindowSource {
    var key = ProcessKey(bundleIdentifier: "com.colliderli.iina", processIdentifier: 9)
    var count = 1
    var fails = false
    var app: Callback?
    var window: Callback?
    var ticks: [Callback] = []
    var quits: [ProcessKey] = []
    func processes() -> Set<ProcessKey> { [key] }
    func changes(_ notify: @escaping Callback) -> Cancel { app = notify; return { self.app = nil } }
    func watch(_ key: ProcessKey, _ notify: @escaping Callback) throws -> Cancel {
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

    func testOutputRequiresFreshFocusAndControl() async {
        var pipeline = WheelPipeline()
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
