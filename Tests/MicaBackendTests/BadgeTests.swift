import Foundation
import MicaCore
import NoBadgeCore
import XCTest
@testable import MicaBackend

@MainActor
private final class SyntheticFocus: FocusSource {
    var accessible = true
    var mode = "work"
    var changed: Callback?
    func read() throws -> FocusObservation {
        let records = mode.isEmpty ? "[]" : #"[{"assertionDetails":{"assertionDetailsModeIdentifier":"\#(mode)"}}]"#
        return FocusDecoder.decode(assertions: Data(#"{"header":{"version":8},"data":[{"storeAssertionRecords":\#(records)}]}"#.utf8))
    }
    func observe(_ callback: @escaping Callback) throws -> Cancel {
        changed = callback
        return { self.changed = nil }
    }
}

private actor Refresh: DaemonRefreshing {
    var broken = false
    func fault(_ value: Bool) { broken = value }
    func refresh() throws { if broken { throw BackendError.recoveryPending } }
}

@MainActor
private final class BadgeFixture {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let focus = SyntheticFocus(), refresh = Refresh(), setup = FakeSetup(), store = FaultStore()
    var file: URL { directory.appendingPathComponent("synthetic.plist") }

    init() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let apps: [[String: Any]] = [["bundle-id": "a", "flags": 7], ["bundle-id": "b", "flags": 5],
                                     ["bundle-id": "c", "flags": 15]]
        try PropertyListSerialization.data(fromPropertyList: ["apps": apps, "version": 1], format: .binary, options: 0)
            .write(to: file)
        setup.grants = [.fullDiskAccess]
        store.saved.noBadge = .init(managedApplications: [.init(bundleIdentifier: "a"), .init(bundleIdentifier: "b")],
                                   selectedFocuses: [.init(identifier: "work")])
    }

    func coordinator(_ build: String = "26A434") throws -> BadgeCoordinator {
        try BadgeCoordinator(platform: .init(version: .init(majorVersion: 27, minorVersion: 0, patchVersion: 0),
                                             build: build, architecture: "arm64"),
            store: FileNotificationStore(url: file, usePreferencesService: false, useContainerPreferences: false),
            journal: FileJournalStore(url: directory.appendingPathComponent("recovery/journal")),
            refresher: refresh, focus: focus, delay: .zero, interval: 0)
    }

    func flags() throws -> [Int64] {
        try NotificationSnapshot(data: Data(contentsOf: file)).records.map(\.flags)
    }
}

@MainActor
final class BadgeTests: XCTestCase {
    func testScopeFocusRevocationAndRestart() async throws {
        let f = try BadgeFixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let coordinator = try f.coordinator()
        let app = makeBackend(f.store, f.setup, badges: coordinator)
        try await app.send(.start)
        try await app.send(.change(.module(.noBadge, true)))
        XCTAssertEqual(try f.flags(), [5, 5, 15])
        XCTAssertEqual(app.state.badgeStatus.hidden, 1)
        for mode in ["", "work", "other", "work"] {
            f.focus.mode = mode
            try await coordinator.refresh()
            XCTAssertEqual(try f.flags().first, mode == "work" ? 5 : 7)
        }
        var config = f.store.saved.noBadge
        config.managedApplications = [.init(bundleIdentifier: "c")]
        try await app.send(.change(.badges(config)))
        XCTAssertEqual(try f.flags(), [7, 5, 13])
        f.focus.accessible = false
        f.setup.grants = []
        try await app.send(.recheck)
        try await app.send(.change(.module(.noBadge, false)))
        XCTAssertTrue(app.state.recoveryPending)
        XCTAssertNil(f.focus.changed)
        let next = makeBackend(f.store, f.setup, badges: try f.coordinator())
        try await next.send(.start)
        XCTAssertTrue(next.state.recoveryPending)
        f.focus.accessible = true
        f.setup.grants = [.fullDiskAccess]
        try await next.send(.restoreBadges)
        XCTAssertFalse(next.state.recoveryPending)
        XCTAssertEqual(try f.flags(), [7, 5, 15])
        do { try await next.send(.restoreBadges); XCTFail() } catch {}
        XCTAssertEqual(try f.flags(), [7, 5, 15])
    }

    func testUnsupportedBuildAndInterruptedWrite() async throws {
        let f = try BadgeFixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let blocked = makeBackend(f.store, f.setup, badges: try f.coordinator("260A434"))
        try await blocked.send(.start)
        try await blocked.send(.change(.module(.noBadge, true)))
        XCTAssertEqual(blocked.state.failures[.module(.noBadge)], .incompatible)
        XCTAssertEqual(try f.flags(), [7, 5, 15])
        let app = makeBackend(f.store, f.setup, badges: try f.coordinator())
        await f.refresh.fault(true)
        try await app.send(.start)
        XCTAssertTrue(app.state.recoveryPending)
        await f.refresh.fault(false)
        try await app.send(.change(.module(.noBadge, false)))
        try await app.send(.restoreBadges)
        XCTAssertEqual(try f.flags(), [7, 5, 15])
        XCTAssertFalse(app.state.recoveryPending)
    }
}
