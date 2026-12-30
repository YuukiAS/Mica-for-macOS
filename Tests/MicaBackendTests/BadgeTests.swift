import Foundation
import MicaCore
import NoBadgeCore
import XCTest
@testable import MicaBackend

@MainActor
private final class SyntheticFocus: FocusSource {
    var allowRead = true
    func checkAccess() throws {
        guard allowRead else { throw BackendError.setup(.fullDiskAccess) }
    }
    var mode = "work"
    var changed: Callback?
    var partial = false
    var reads = 0
    func read() throws -> FocusObservation {
        reads += 1
        if partial { return FocusDecoder.decode(assertions: Data("{".utf8)) }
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

    func coordinator(_ build: String = "26A434", source: (any FocusSource)? = nil) throws -> BadgeCoordinator {
        try BadgeCoordinator(platform: .init(version: .init(majorVersion: 27, minorVersion: 0, patchVersion: 0),
                                             build: build, architecture: "arm64"),
            store: FileNotificationStore(url: file, usePreferencesService: false, useContainerPreferences: false),
            journal: FileJournalStore(url: directory.appendingPathComponent("recovery/journal")),
            refresher: refresh, focus: source ?? focus, delay: .zero, interval: 0)
    }

    func flags() throws -> [Int64] {
        try NotificationSnapshot(data: Data(contentsOf: file)).records.map(\.flags)
    }
}

@MainActor
final class BadgeTests: XCTestCase {
    func testFocusWatcherDebouncesAndSurvivesPartialSnapshot() async throws {
        let f = try BadgeFixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let app = makeBackend(f.store, f.setup, badges: try f.coordinator())
        try await app.send(.start)
        try await app.send(.change(.module(.noBadge, true)))
        let before = app.state.badgeStatus
        XCTAssertEqual(before.hidden, 1)
        f.focus.partial = true
        for _ in 0..<5 { f.focus.changed?() }
        try await waitForEvent { app.state.lastError != nil || !app.state.running.contains(.module(.noBadge)) }
        XCTAssertEqual(f.focus.reads, 2)
        XCTAssertEqual(app.state.lastError, .invalidSnapshot)
        XCTAssertTrue(app.state.running.contains(.module(.noBadge)))
        XCTAssertEqual(app.state.badgeStatus, before)
        XCTAssertEqual(try f.flags(), [5, 5, 15])
        f.focus.partial = false
        f.focus.mode = "other"
        try XCTUnwrap(f.focus.changed)()
        try await waitForEvent { app.state.badgeStatus.active == ["other"] }
        XCTAssertEqual(f.focus.reads, 3)
        XCTAssertEqual(try f.flags(), [7, 5, 15])
        XCTAssertFalse(app.state.recoveryPending)
        XCTAssertNil(app.state.lastError)
        f.focus.allowRead = false
        f.focus.changed?()
        try await waitForEvent { app.state.failures[.module(.noBadge)] == .setup(.fullDiskAccess) }
        XCTAssertNil(f.focus.changed)
        XCTAssertFalse(app.state.running.contains(.module(.noBadge)))
        XCTAssertEqual(try f.flags(), [7, 5, 15])
        try await app.send(.shutdown)
    }

    func testFocusAccessSeparatesMissingSnapshotFromUnavailableStore() async throws {
        let f = try BadgeFixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let missing = f.directory.appendingPathComponent("missing.plist")
        let focus = DiskFocus(directory: f.directory, notificationURL: f.file)
        XCTAssertTrue(focus.accessible)
        XCTAssertThrowsError(try focus.checkAccess()) { error in
            XCTAssertEqual(error as? BackendError, .invalidSnapshot)
        }
        XCTAssertFalse(DiskFocus(directory: f.directory, notificationURL: missing).accessible)
    }

    func testFocusFileReplacementPreservesSuppressionUntilValidRead() async throws {
        let f = try BadgeFixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let directory = f.directory.appendingPathComponent("Focus")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let file = directory.appendingPathComponent("Assertions.json")
        let records = #"[{"assertionDetails":{"assertionDetailsModeIdentifier":"work"}}]"#
        func write(_ records: String) throws {
            try Data(#"{"header":{"version":8},"data":[{"storeAssertionRecords":\#(records)}]}"#.utf8)
                .write(to: file, options: .atomic)
        }
        try write(records)
        let focus = DiskFocus(directory: directory, notificationURL: f.file)
        f.setup.diskReady = { focus.accessible }
        let app = makeBackend(f.store, f.setup, badges: try f.coordinator(source: focus))
        try await app.send(.start)
        try await app.send(.change(.module(.noBadge, true)))
        XCTAssertEqual(try f.flags(), [5, 5, 15])
        try FileManager.default.removeItem(at: file)
        try await waitForEvent { app.state.lastError != nil || !app.state.running.contains(.module(.noBadge)) }
        XCTAssertEqual(app.state.lastError, .invalidSnapshot)
        try await app.send(.recheck)
        XCTAssertNil(app.state.missing[.module(.noBadge)])
        XCTAssertEqual(app.state.badgeStatus.active, ["work"])
        XCTAssertEqual(try f.flags(), [5, 5, 15])
        guard app.state.running.contains(.module(.noBadge)) else { return XCTFail("Watcher stopped") }
        try write("[]")
        try await waitForEvent { app.state.badgeStatus.active == [] }
        XCTAssertNil(app.state.lastError)
        XCTAssertEqual(try f.flags(), [7, 5, 15])
        try await app.send(.shutdown)
    }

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
        f.focus.allowRead = false
        f.setup.grants = []
        try await app.send(.recheck)
        try await app.send(.change(.module(.noBadge, false)))
        XCTAssertTrue(app.state.recoveryPending)
        XCTAssertNil(f.focus.changed)
        let next = makeBackend(f.store, f.setup, badges: try f.coordinator())
        try await next.send(.start)
        XCTAssertTrue(next.state.recoveryPending)
        f.focus.allowRead = true
        f.setup.grants = [.fullDiskAccess]
        try await next.send(.restoreBadges)
        XCTAssertFalse(next.state.recoveryPending)
        XCTAssertEqual(try f.flags(), [7, 5, 15])
        do { try await next.send(.restoreBadges); XCTFail() } catch {}
        XCTAssertEqual(try f.flags(), [7, 5, 15])
    }

    func testDisabledWithFailedRestoreDropsLiveFocusAndRejectsLateUpdates() async throws {
        let f = try BadgeFixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let wheel = Probe(), quit = Probe(), cut = Probe()
        let app = makeBackend(f.store, f.setup, wheel: wheel, quit: quit,
                              badges: try f.coordinator(), cut: cut)
        f.setup.grants.insert(.accessibility)
        f.store.saved.modules.ctrlWheel = true
        f.store.saved.modules.autoQuit = true
        f.store.saved.modules.clickMate = true
        f.store.saved.clickMate.features.finderCut = true
        f.store.saved.modules.noBadge = true
        let peers: Set<MicaFeatureID> = [.module(.ctrlWheel), .module(.autoQuit), .clickMate(.finderCut)]
        try await app.send(.start)
        XCTAssertEqual(app.state.running, peers.union([.module(.noBadge)]))
        XCTAssertEqual(app.state.badgeStatus.active, ["work"])
        let late = try XCTUnwrap(f.focus.changed)
        let reads = f.focus.reads
        f.setup.grants.remove(.fullDiskAccess)
        f.focus.allowRead = false
        try await app.send(.change(.module(.noBadge, false)))
        XCTAssertFalse(f.store.saved.modules.noBadge)
        XCTAssertEqual(app.state.running, peers)
        XCTAssertEqual(app.state.badgeStatus, BadgeStatus())
        XCTAssertNil(f.focus.changed)
        XCTAssertTrue(app.state.recoveryPending)
        XCTAssertEqual(try f.flags(), [5, 5, 15])
        f.setup.probes.removeAll()
        f.focus.allowRead = true
        f.setup.grants.insert(.fullDiskAccess)
        late()
        try await app.send(.recheck)
        XCTAssertFalse(f.setup.probes.contains(.fullDiskAccess))
        XCTAssertTrue(app.state.recoveryPending)
        XCTAssertEqual(try f.flags(), [5, 5, 15])
        await f.refresh.fault(true)
        do { try await app.send(.restoreBadges); XCTFail("Restore refresh must fail") }
        catch BackendError.recoveryPending {}
        let retry = try XCTUnwrap(app.state.retryID)
        XCTAssertTrue(app.state.recoveryPending)
        XCTAssertEqual(try f.flags(), [7, 5, 15])
        await f.refresh.fault(false)
        try await app.send(.retry(retry))
        XCTAssertFalse(app.state.recoveryPending)
        XCTAssertEqual(app.state.badgeStatus, BadgeStatus())
        XCTAssertEqual(try f.flags(), [7, 5, 15])
        XCTAssertEqual(app.state.running, peers)
        XCTAssertEqual(f.focus.reads, reads)
        for service in [wheel, quit, cut] {
            XCTAssertEqual(service.starts, 1)
            XCTAssertEqual(service.stops, 0)
        }
        try await app.send(.shutdown)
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
