import Foundation
import XCTest
import MicaCore
import MicaBackend

@MainActor
final class FakeSetup: SystemSetup {
    var grants: Set<MicaSetupRequirement> = []
    var diskReady: (() -> Bool)?
    var probes: [MicaSetupRequirement] = []
    var guides: [MicaSetupRequirement] = []
    var login = LoginStatus.disabled
    var rejectLogin = false
    func status(_ requirement: MicaSetupRequirement, preferences: MicaPreferences) -> MicaSetupStatus {
        probes.append(requirement)
        if requirement == .fullDiskAccess, let diskReady { return diskReady() ? .satisfied : .missing }
        return grants.contains(requirement) ? .satisfied : .missing
    }
    func guide(_ requirement: MicaSetupRequirement) throws { guides.append(requirement) }
    func registerLogin(_ enabled: Bool) throws {
        if rejectLogin { throw BackendError.registration }
        login = enabled ? .registered : .disabled
    }
}

@MainActor
final class Probe: BadgeService {
    var starts = 0
    var stops = 0
    var late: (@MainActor @Sendable (ServiceEvent) -> Void)?
    var dirty = false
    func start(_ preferences: MicaPreferences, report: @escaping @MainActor @Sendable (ServiceEvent) -> Void) async throws {
        starts += 1
        late = report
        await Task.yield()
    }
    func stop() async throws { stops += 1 }
    func pending() async throws -> Bool { dirty }
    func restore() async throws { dirty = false }
}

final class FaultStore: MicaPreferencesStore {
    var saved = MicaPreferences.defaults
    var reject = false
    func load() throws -> MicaPreferences { saved }
    func save(_ value: MicaPreferences) throws {
        if reject { throw BackendError.saveFailed }
        saved = value
    }
}

@MainActor
func makeBackend(_ store: any MicaPreferencesStore, _ system: FakeSetup,
                 wheel: (any FeatureService)? = nil, quit: (any FeatureService)? = nil,
                 badges: (any BadgeService)? = nil, finder: (any FeatureService)? = nil,
                 cut: (any FeatureService)? = nil, shots: (any FeatureService)? = nil) -> MicaBackend {
    MicaBackend(store: store, setup: system, wheel: wheel ?? Probe(), autoQuit: quit ?? Probe(),
                badges: badges ?? Probe(), finder: finder ?? Probe(), cut: cut ?? Probe(), screenshots: shots ?? Probe())
}

@MainActor
func waitForEvent(_ observed: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
    let until = ContinuousClock.now + .seconds(2)
    while !observed() && ContinuousClock.now < until {
        try await Task.sleep(for: .milliseconds(5))
    }
    XCTAssertTrue(observed(), "Event not delivered", file: file, line: line)
}

@MainActor
final class BackendTests: XCTestCase {
    func testPublicLifecycleAndPartialCoverage() async throws {
        let setup = FakeSetup(), finder = Probe(), store = FaultStore()
        let app = makeBackend(store, setup, finder: finder)
        var feed = app.updates().makeAsyncIterator()
        let first = await feed.next()
        XCTAssertFalse(first!.started)
        try await app.send(.start)
        try await app.send(.change(.feature(.finderTools, true)))
        XCTAssertTrue(setup.probes.isEmpty)
        try await app.send(.change(.feature(.finderTools, false)))
        try await app.send(.change(.module(.clickMate, true)))
        XCTAssertEqual(app.state.clickMate, .empty)
        setup.grants = [.folderAccess, .finderExtension]
        try await app.send(.change(.feature(.finderTools, true)))
        try await app.send(.change(.feature(.screenshots, true)))
        try await app.send(.recheck)
        XCTAssertEqual(finder.starts, 1)
        XCTAssertEqual(app.state.clickMate, .partial)
        XCTAssertEqual(app.state.activeFeatures, [.finderTools])
        XCTAssertTrue(setup.guides.isEmpty)
        try await app.send(.guide(.screenRecording))
        setup.grants.insert(.screenRecording)
        try await app.send(.recheck)
        XCTAssertEqual(app.state.clickMate, .active)
        setup.grants.remove(.folderAccess)
        try await app.send(.recheck)
        XCTAssertEqual(finder.stops, 1)
        try await app.send(.change(.module(.clickMate, false)))
        finder.late?(.failed(.offline))
        await Task.yield()
        XCTAssertTrue(app.state.failures.isEmpty)
        XCTAssertEqual(app.state.selectedFeatures.count, 2)
        let restarted = makeBackend(store, setup)
        try await restarted.send(.start)
        XCTAssertEqual(restarted.state.preferences, app.state.preferences)
        XCTAssertEqual(setup.guides, [.screenRecording])
    }

    func testAtomicMigrationProtectionAndRestart() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("prefs")
        let file = FileMicaPreferencesStore(fileURL: url)
        let setup = FakeSetup()
        let app = makeBackend(file, setup)
        for (json, error) in [("{", BackendError.corruptPreferences), (#"{"schemaVersion":9}"#, .newerSchema(9))] {
            try Data(json.utf8).write(to: url)
            do { try await app.send(.start); XCTFail() } catch { XCTAssertEqual(error as? BackendError, json == "{" ? .corruptPreferences : .newerSchema(9)) }
            XCTAssertFalse(app.state.started)
            XCTAssertEqual(app.state.lastError, error)
        }
        try Data(#"{"schemaVersion":1,"modules":{"ctrlWheel":true}}"#.utf8).write(to: url)
        setup.grants = [.accessibility]
        try await app.send(.start)
        try await app.send(.change(.add("com.colliderli.iina")))
        try await app.send(.shutdown)
        let second = makeBackend(file, setup)
        try await second.send(.start)
        XCTAssertEqual(second.state.preferences.schemaVersion, 2)
        XCTAssertEqual(second.state.preferences.revision, 1)
        XCTAssertEqual(second.state.running, [.module(.ctrlWheel)])
    }

    func testLockPathFailurePreservesSettingsAndRetry() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("prefs.json")
        let sidecar = url.appendingPathExtension("lock")
        let store = FileMicaPreferencesStore(fileURL: url)
        let app = makeBackend(store, FakeSetup())
        try await app.send(.start)
        try await app.send(.change(.add("example.player")))
        let saved = app.state.preferences
        let undo = try XCTUnwrap(app.state.undoID)
        let original = root.appendingPathComponent("original.lock")
        try FileManager.default.moveItem(at: sidecar, to: original)
        try FileManager.default.createSymbolicLink(at: sidecar, withDestinationURL: original)
        do { try await app.send(.change(.add("example.writer"))); XCTFail() }
        catch BackendError.saveFailed {}
        let retry = try XCTUnwrap(app.state.retryID)
        XCTAssertEqual(app.state.undoID, undo)
        XCTAssertEqual(app.state.preferences, saved)
        XCTAssertEqual(try store.load(), saved)
        XCTAssertNil(app.state.preferenceIssue)
        try FileManager.default.removeItem(at: sidecar)
        try FileManager.default.moveItem(at: original, to: sidecar)
        try await app.send(.retry(retry))
        let final = try store.load()
        XCTAssertEqual(final.revision, 2)
        XCTAssertEqual(final.autoQuit.monitored, ["example.player", "example.writer"])
        XCTAssertEqual(final, app.state.preferences)
        try await app.send(.shutdown)
    }

    func testExplicitReloadUsesLatestSnapshotWithoutReplayingRetryOrLogin() async throws {
        let store = FaultStore(), setup = FakeSetup(), wheel = Probe()
        setup.grants = [.accessibility]
        let app = makeBackend(store, setup, wheel: wheel)
        try await app.send(.start)
        try await app.send(.change(.module(.autoQuit, true)))
        let saved = store.saved
        let undo = try XCTUnwrap(app.state.undoID)
        store.reject = true
        do { try await app.send(.change(.module(.ctrlWheel, true))); XCTFail() }
        catch BackendError.saveFailed {}
        let retry = try XCTUnwrap(app.state.retryID)
        XCTAssertNil(app.state.preferenceIssue)
        XCTAssertEqual(app.state.undoID, undo)
        XCTAssertEqual(store.saved, saved)
        store.reject = false
        // Another writer need not have advanced the revision.
        store.saved.modules.autoQuit = false
        do { try await app.send(.retry(retry)); XCTFail() }
        catch BackendError.staleOperation {}
        XCTAssertEqual(app.state.preferenceIssue, .staleOperation)
        XCTAssertNil(app.state.undoID)
        XCTAssertNil(app.state.retryID)
        try await app.send(.recheck)
        XCTAssertTrue(app.state.canReloadPreferences)
        XCTAssertEqual(app.state.preferences, saved)
        XCTAssertEqual(app.state.running, [.module(.autoQuit)])
        store.saved.launchAtLogin = true
        store.saved.autoQuit.allowlist.insert("example.writer")
        let latest = store.saved
        try await app.send(.reloadPreferences)
        XCTAssertNil(app.state.preferenceIssue)
        XCTAssertEqual(app.state.preferences, latest)
        XCTAssertEqual(store.saved, latest)
        XCTAssertTrue(app.state.running.isEmpty)
        XCTAssertEqual(setup.login, .disabled)
        for action in [BackendAction.undo(undo), .retry(retry), .reloadPreferences] {
            do { try await app.send(action); XCTFail("Old request accepted") }
            catch BackendError.staleOperation {}
        }
        XCTAssertEqual(wheel.starts, 0)
        try await app.send(.change(.module(.autoQuit, true)))
        XCTAssertTrue(store.saved.modules.autoQuit)
        XCTAssertEqual(store.saved.autoQuit.allowlist, latest.autoQuit.allowlist)
        XCTAssertFalse(store.saved.modules.ctrlWheel)
        XCTAssertEqual(setup.login, .disabled)
        try await app.send(.shutdown)
    }

    func testUndoTargetFollowsOnlyTheCommittedSetting() async throws {
        let store = FaultStore()
        let app = makeBackend(store, FakeSetup())
        try await app.send(.start)
        XCTAssertNil(app.state.settingUndo)
        try await app.send(.change(.module(.autoQuit, true)))
        let first = try XCTUnwrap(app.state.settingUndo)
        XCTAssertEqual(first.target, .module(.autoQuit))
        XCTAssertEqual(first.id, app.state.undoID)
        XCTAssertFalse(first.isRedo)

        try await app.send(.undo(first.id))
        let redo = try XCTUnwrap(app.state.settingUndo)
        XCTAssertTrue(redo.isRedo)
        XCTAssertEqual(redo.target, first.target)
        XCTAssertFalse(store.saved.modules.autoQuit)
        try await app.send(.change(.module(.noBadge, false))) // no change
        do { try await app.send(.undo(first.id)); XCTFail() } catch {}
        XCTAssertEqual(app.state.settingUndo, redo)
        try await app.send(.undo(redo.id))
        let next = try XCTUnwrap(app.state.settingUndo)
        XCTAssertEqual(next.target, first.target)
        XCTAssertFalse(next.isRedo)
        XCTAssertTrue(store.saved.modules.autoQuit)

        store.reject = true
        do { try await app.send(.change(.login(true))); XCTFail() } catch {}
        XCTAssertEqual(app.state.settingUndo, next)
        store.reject = false
        try await app.send(.retry(XCTUnwrap(app.state.retryID)))
        let login = try XCTUnwrap(app.state.settingUndo)
        XCTAssertEqual(login.target, .login)
        XCTAssertFalse(login.isRedo)
        try await app.send(.undo(login.id))
        try await app.send(.change(.feature(.screenshots, true)))
        XCTAssertEqual(app.state.settingUndo?.target, .feature(.screenshots))
        XCTAssertEqual(app.state.settingUndo?.isRedo, false)
        XCTAssertTrue(store.saved.modules.autoQuit)
        XCTAssertFalse(store.saved.launchAtLogin)
        try await app.send(.shutdown)
        XCTAssertNil(app.state.settingUndo)
    }

    func testWriteFailureRetryUndoAndConcurrency() async throws {
        let store = FaultStore(), setup = FakeSetup(), tap = Probe()
        setup.grants = [.accessibility]
        let app = makeBackend(store, setup, wheel: tap)
        try await app.send(.start)
        store.reject = true
        do { try await app.send(.change(.module(.ctrlWheel, true))); XCTFail() } catch {}
        XCTAssertEqual(app.state.lastError, .saveFailed)
        XCTAssertEqual(tap.starts, 0)
        store.reject = false
        try await app.send(.retry(XCTUnwrap(app.state.retryID)))
        let old = try XCTUnwrap(app.state.undoID)
        async let one = app.send(.change(.add("A")))
        async let two = app.send(.change(.add("B")))
        _ = try await (one, two)
        XCTAssertEqual(store.saved.autoQuit.allowlist, ["A", "B"])
        do { try await app.send(.undo(old)); XCTFail() } catch {}
        XCTAssertEqual(app.state.lastError, .staleOperation)
        try await app.send(.undo(XCTUnwrap(app.state.undoID)))
        XCTAssertEqual(store.saved.autoQuit.allowlist.count, 1)
        XCTAssertEqual(tap.starts, 1)
        store.saved.revision += 1
        do { try await app.send(.change(.add("C"))); XCTFail() } catch {}
        XCTAssertEqual(app.state.lastError, .staleOperation)
    }

    func testRegistrationDoesNotOutliveGenerationAndRetryCannotRetarget() async throws {
        let setup = FakeSetup(), store = FaultStore(), tap = Probe()
        let app = makeBackend(store, setup, wheel: tap)
        setup.grants = [.accessibility]
        try await app.send(.start)
        try await app.send(.change(.module(.ctrlWheel, true)))
        let stale = try XCTUnwrap(tap.late)
        try await app.send(.change(.module(.ctrlWheel, false)))
        try await app.send(.change(.module(.ctrlWheel, true)))
        stale(.failed(.unavailable))
        await Task.yield()
        try await app.send(.change(.module(.ctrlWheel, true)))
        XCTAssertEqual(tap.starts, 2)
        XCTAssertEqual(tap.stops, 1)
        store.reject = true
        do { try await app.send(.change(.module(.ctrlWheel, false))); XCTFail() } catch {}
        let failed = try XCTUnwrap(app.state.retryID)
        store.reject = false
        try await app.send(.change(.module(.autoQuit, true)))
        do { try await app.send(.retry(failed)); XCTFail() } catch {}
        XCTAssertTrue(app.state.preferences.modules.ctrlWheel)
        XCTAssertTrue(app.state.running.contains(.module(.autoQuit)))
        try await app.send(.shutdown)
        XCTAssertNil(app.state.undoID)
        XCTAssertTrue(app.state.running.isEmpty)
    }

    func testRetryLoginAfterFailedUndoAndForegroundCheck() async throws {
        let setup = FakeSetup()
        let app = makeBackend(FaultStore(), setup)
        try await app.send(.start)
        try await app.send(.change(.login(true)))
        setup.rejectLogin = true
        do {
            try await app.send(.undo(XCTUnwrap(app.state.undoID)))
            XCTFail()
        } catch { XCTAssertEqual(error as? BackendError, .registration) }
        let retry = try XCTUnwrap(app.state.retryID)
        try await app.send(.recheck)
        XCTAssertEqual(app.state.retryID, retry)
        setup.rejectLogin = false
        try await app.send(.retry(retry))
        XCTAssertFalse(app.state.preferences.launchAtLogin)
        XCTAssertEqual(app.state.login, .disabled)
    }

    func testLoginAndConflicts() async throws {
        let setup = FakeSetup()
        setup.rejectLogin = true
        setup.grants = [.screenRecording, .accessibility]
        let app = makeBackend(FaultStore(), setup)
        try await app.send(.start)
        do { try await app.send(.change(.login(true))); XCTFail() } catch {}
        XCTAssertTrue(app.state.preferences.launchAtLogin)
        XCTAssertEqual(app.state.login, .disabled)
        setup.rejectLogin = false
        try await app.send(.retry(XCTUnwrap(app.state.retryID)))
        XCTAssertEqual(app.state.login, .registered)
        try await app.send(.change(.module(.clickMate, true)))
        try await app.send(.change(.feature(.finderCut, true)))
        try await app.send(.change(.feature(.screenshots, true)))
        try await app.send(.change(.shortcut(.screenshots, .finderCutDefault)))
        XCTAssertEqual(app.state.failures[.clickMate(.screenshots)], .shortcutConflict)
        XCTAssertEqual(app.state.activeFeatures, [.finderCut])
    }
}
