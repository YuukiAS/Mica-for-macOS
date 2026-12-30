import Foundation
import MicaCore
import XCTest
@testable import MicaBackend

@MainActor
private final class Volumes: FolderSystem {
    var offline = false
    var stale: UUID?
    var replacement = false
    var readOnly = false
    var opened = 0
    var attempts = 0
    var rejected: URL?

    func grant(_ directory: URL, id: UUID) throws -> FolderGrant {
        guard directory != rejected else { throw BackendError.staleBookmark }
        let target = directory.resolvingSymlinksInPath()
        return FolderGrant(id: id, directory: target, volume: try inspect(target).volume, bookmark: Data([1]))
    }

    func open(_ grant: FolderGrant) throws -> Scope {
        attempts += 1
        if grant.id == stale { throw BackendError.staleBookmark }
        let info = try inspect(grant.directory)
        opened += 1
        return Scope(grant.directory, info.volume) { self.opened -= 1 }
    }

    func inspect(_ url: URL) throws -> (volume: String, readable: Bool, writable: Bool) {
        let external = url.pathComponents.contains("External")
        if external && offline { throw BackendError.offline }
        let volume = external ? (replacement ? "wrong" : "external") : "local"
        return (volume, FileManager.default.fileExists(atPath: url.path), !readOnly)
    }
}

@MainActor
private final class Outputs: FinderEffects {
    var copied: [String] = []
    var opened: [String] = []
    var opening: (@MainActor () async throws -> Void)?
    func copy(_ text: String) throws { copied.append(text) }
    func open(_ urls: [URL], with bundle: String) async throws {
        try await opening?()
        opened.append(bundle)
    }
    func reveal(_ urls: [URL]) throws { throw BackendError.unavailable }
    func toggleHidden() throws { throw BackendError.unavailable }
}

@MainActor
final class SyntheticCut: CutIO {
    var ready = true
    var count = 0
    var urls: [URL] = []
    var posted: [Bool] = []
    var input: ((KeyboardShortcut) -> Bool)?
    var tapFailed: Callback?
    var postError: BackendError?
    var tick: Callback?
    var time: Duration = .zero
    func install(_ handle: @escaping (KeyboardShortcut) -> Bool, failure: @escaping Callback) throws -> Cancel {
        input = handle
        tapFailed = failure
        return { self.input = nil; self.tapFailed = nil }
    }
    func post(move: Bool) throws {
        if let postError { throw postError }
        posted.append(move)
    }
    func service() -> CutService {
        CutService(self, schedule: { ms, check in
            XCTAssertEqual(ms, 20)
            self.tick = check
            return { self.tick = nil }
        }, now: { self.time })
    }
}

@MainActor
private final class Rig {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let volumes = Volumes(), effects = Outputs(), io = SyntheticCut(), setup = FakeSetup()
    let preferences = FaultStore()
    lazy var folders = Folders(volumes)
    lazy var link = SharedChannel(root)
    lazy var cut = io.service()
    lazy var host = FinderHost(channel: link, folders: folders, cut: cut, effects: effects)
    lazy var app = makeBackend(preferences, setup, finder: host, cut: cut)
    lazy var receiver = FinderReceiver(channel: link, folders: folders, monitor: { [weak self] in self?.monitored = $0 })
    var monitored: Set<URL> = []

    func folder(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }

    func start(_ directories: [URL]) async throws {
        setup.grants = [.finderExtension, .accessibility]
        try await app.send(.start)
        try await app.send(.change(.module(.clickMate, true)))
        try await app.send(.change(.feature(.finderTools, true)))
        try await app.send(.change(.feature(.finderCut, true)))
        setup.grants.insert(.folderAccess)
        try await app.selectFolders(directories)
        try receiver.start()
    }

    func finish() async throws {
        try await app.send(.shutdown)
        receiver.stop()
        XCTAssertEqual(volumes.opened, 0)
        try FileManager.default.removeItem(at: root)
    }
}

@MainActor
final class FinderTests: XCTestCase {
    func testFolderListResolvesEachBookmarkOnlyOnce() async throws {
        let r = Rig()
        let folders = try (0..<12).map { try r.folder(String($0)) }
        try await r.start(folders)
        let before = r.volumes.attempts
        let snapshot = try r.app.directoryAccessSnapshot()
        XCTAssertEqual(snapshot.count, folders.count)
        XCTAssertEqual(r.volumes.attempts - before, folders.count)
        try await r.finish()
    }

    func testMissingContainerOnlyBlocksFinderTools() async throws {
        let setup = FakeSetup()
        setup.grants = [.accessibility, .finderExtension, .folderAccess]
        let app = makeBackend(FaultStore(), setup, finder: MissingFinderContainer())
        try await app.send(.start)
        XCTAssertTrue(app.state.failures.isEmpty)
        try await app.send(.change(.module(.ctrlWheel, true)))
        try await app.send(.change(.module(.clickMate, true)))
        try await app.send(.change(.feature(.finderCut, true)))
        try await app.send(.change(.feature(.finderTools, true)))
        XCTAssertEqual(app.state.running, [.module(.ctrlWheel), .clickMate(.finderCut)])
        XCTAssertEqual(app.state.failures, [.clickMate(.finderTools): .missingContainer])
        XCTAssertNil(app.state.finderCoverage)
    }

    func testDamagedCommandDoesNotDropValidSiblings() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let channel = SharedChannel(root)
        try channel.publish(.init(sequence: 1, enabled: true, cut: false, settings: .init(), order: []))
        let id = UUID()
        try channel.submit(.init(id: id, sequence: 1, context: .init(directory: root, selection: [], blank: true),
                                 token: "command:copyPOSIXPath", created: .now))
        try Data([0]).write(to: channel.directory.appendingPathComponent("broken.command"))
        XCTAssertEqual(try channel.drain().map(\.id), [id])
        XCTAssertTrue(try channel.drain().isEmpty)
    }

    func testReceiverRecoversWhenChannelInitiallyUnavailable() async throws {
        let rig = Rig()
        let manager = FileManager.default
        try manager.createDirectory(at: rig.root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: rig.root) }
        try Data().write(to: rig.link.directory)
        XCTAssertThrowsError(try rig.receiver.start())
        XCTAssertNotNil(rig.receiver.failure)
        XCTAssertTrue(rig.monitored.isEmpty)
        try manager.removeItem(at: rig.link.directory)
        try rig.receiver.start()
        defer { rig.receiver.stop() }
        XCTAssertNil(rig.receiver.failure)
        try await rig.start([rig.folder("Recovered")])
        for _ in 0..<40 where rig.monitored.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(rig.monitored.count, 1)
        try await rig.app.send(.shutdown)
    }

    func testReceiverStartsBeforeFirstHostPublication() async throws {
        let r = Rig()
        let dir = try r.folder("Desktop")
        let context = FinderContext(directory: dir, selection: [], blank: true)
        try r.receiver.start()
        XCTAssertTrue(r.receiver.menu(context).isEmpty)
        XCTAssertEqual(r.receiver.sequence, 0)
        let received = expectation(description: "first publication")
        let observer = FinderReceiver(channel: r.link, folders: r.folders) { directories in
            if directories.contains(dir) { received.fulfill() }
        }
        try observer.start()
        r.setup.grants = [.folderAccess, .finderExtension]
        try await r.app.send(.start)
        try await r.app.send(.change(.feature(.finderTools, true)))
        try await r.app.send(.change(.module(.clickMate, true)))
        try await r.app.selectFolders([dir])
        let result = await XCTWaiter.fulfillment(of: [received], timeout: 2)
        XCTAssertEqual(result, .completed)
        XCTAssertTrue(observer.menu(context).contains { $0.token == "template:txt" })
        observer.stop()
        try await r.finish()
    }

    func testBatchGrantsRealCreationReadOnlyAndSymlinks() async throws {
        let r = Rig()
        let desk = try r.folder("Desktop"), docs = try r.folder("Documents"), downloads = try r.folder("Downloads")
        let code = try r.folder("Code"), child = try r.folder("Code/sub/nested"), outside = try r.folder("Code-old")
        let usb = try r.folder("External/work")
        let link = code.appendingPathComponent("redirect")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        try await r.start([desk, docs, child, code, usb, downloads, code])
        XCTAssertEqual(r.monitored.count, 5)
        let id = try XCTUnwrap(r.app.state.preferences.clickMate.finder.folders.first { $0.directory == code }?.id)
        r.volumes.readOnly = true
        _ = try await r.app.performFile(.copyDirectory(id))
        XCTAssertEqual(r.effects.copied.last, code.path)
        r.volumes.readOnly = false
        XCTAssertEqual(try r.link.coverage()?.monitored, r.monitored)
        for url in [desk, docs, child, usb, downloads] {
            let blank = FinderContext(directory: url, selection: [outside], blank: true)
            let items = r.receiver.menu(blank)
            XCTAssertFalse(items.contains { $0.token == "selection:cut" })
            XCTAssertTrue(items.contains { $0.topLevel && $0.token == "command:copyPOSIXPath" })
            let result = try await r.app.performFile(.menu("template:txt", blank))
            XCTAssertEqual(try String(contentsOf: XCTUnwrap(result.outputs.first), encoding: .utf8), "")
            XCTAssertEqual(result.outputs.first?.deletingLastPathComponent().path, url.path)
            _ = try await r.app.performFile(.menu("command:copyPOSIXPath", blank))
            XCTAssertEqual(r.effects.copied.last, url.path)
        }
        for url in [outside, link] {
            XCTAssertFalse(try r.app.directoryAccess(url, monitored: r.monitored).readable)
            do { _ = try await r.app.performFile(.menu("template:txt", .init(directory: url, selection: [], blank: true))); XCTFail() }
            catch { XCTAssertEqual(error as? BackendError, .outsideGrant) }
        }
        r.volumes.readOnly = true
        let access = try r.app.directoryAccess(child, monitored: [])
        XCTAssertFalse(access.monitored)
        XCTAssertTrue(access.readable)
        XCTAssertFalse(access.writable)
        let blank = FinderContext(directory: child, selection: [], blank: true)
        XCTAssertFalse(try XCTUnwrap(r.receiver.menu(blank).first { $0.token == "template:txt" }).enabled)
        _ = try await r.app.performFile(.menu("command:copyPOSIXPath", blank))
        XCTAssertEqual(r.effects.copied.last, child.path)
        do { _ = try await r.app.performFile(.menu("template:txt", blank)); XCTFail() }
        catch { XCTAssertEqual(error as? BackendError, .readOnly) }
        try await r.finish()
    }

    func testVolumeIdentityRemountAndTransactionalReselection() async throws {
        let r = Rig()
        let disk = try r.folder("External"), work = try r.folder("Documents")
        try await r.start([work, disk])
        let original = r.preferences.saved.clickMate.finder.folders
        let id = try XCTUnwrap(original.last).id
        for (offline, wrong, expected) in [(true, false, BackendError.offline), (false, true, .wrongVolume)] {
            r.volumes.offline = offline
            r.volumes.replacement = wrong
            try r.receiver.reload()
            XCTAssertEqual(r.receiver.issues[id], expected)
            XCTAssertEqual(try r.app.directoryAccess(disk, monitored: r.monitored).problem, expected)
            XCTAssertTrue(try r.app.directoryAccess(work, monitored: r.monitored).readable)
        }
        r.volumes.replacement = false
        try r.receiver.reload()
        XCTAssertTrue(try r.app.directoryAccess(disk, monitored: r.monitored).monitored)
        r.volumes.stale = id
        try r.receiver.reload()
        XCTAssertEqual(r.receiver.issues[id], .staleBookmark)
        r.volumes.rejected = disk
        do { try await r.app.selectFolders([disk], replacing: id); XCTFail() } catch {}
        XCTAssertEqual(r.preferences.saved.clickMate.finder.folders, original)
        r.volumes.stale = nil
        let replacement = try r.folder("External/reselected")
        try await r.app.selectFolders([replacement], replacing: id)
        let grants = r.preferences.saved.clickMate.finder.folders
        XCTAssertEqual(grants.first, original.first)
        XCTAssertEqual(grants.last?.id, id)
        XCTAssertEqual(grants.last?.directory, replacement)
        try await r.app.removeFolder(id)
        XCTAssertEqual(r.preferences.saved.clickMate.finder.folders.count, 1)
        try await r.finish()
    }

    func testMenuVersionSelectionDisableRestartAndHostDelivery() async throws {
        let r = Rig()
        let dir = try r.folder("Desktop"), folder = try r.folder("Desktop/sub")
        let file = dir.appendingPathComponent("one.txt")
        try Data("abc".utf8).write(to: file)
        try await r.start([dir])
        let old = r.receiver.sequence
        for selection in [[file], [folder], [file, folder]] {
            let ctx = FinderContext(directory: dir, selection: selection, blank: false)
            let item = try XCTUnwrap(r.receiver.menu(ctx).first { $0.token == "command:copyPOSIXPath" })
            XCTAssertEqual(item.argument, selection.count == 1 ? selection[0].lastPathComponent : "2")
            try r.receiver.submit(item.token, from: ctx, sequence: old, current: ctx)
            r.host.drain()
            for _ in 0..<100 where r.effects.copied.count < (selection.count == 2 ? 3 : selection == [file] ? 1 : 2) {
                await Task.yield()
            }
            XCTAssertEqual(r.effects.copied.last, selection.map(\.path).joined(separator: "\n"))
        }
        let ctx = FinderContext(directory: dir, selection: [file], blank: false)
        let stale = try XCTUnwrap(r.link.latest())
        var settings = stale.settings
        settings.hidden.insert("copyPOSIXPath")
        try await r.app.send(.change(.finder(settings, revision: r.app.state.preferences.revision)))
        try r.receiver.reload()
        XCTAssertThrowsError(try r.link.publish(stale))
        XCTAssertThrowsError(try r.link.acknowledge(.init(sequence: old, monitored: [], unavailable: [])))
        XCTAssertThrowsError(try r.receiver.submit("selection:cut", from: ctx, sequence: old, current: ctx))
        r.receiver.stop()
        try r.receiver.start()
        XCTAssertFalse(r.receiver.menu(ctx).contains { $0.token == "command:copyPOSIXPath" })
        try await r.app.send(.change(.module(.clickMate, false)))
        try r.receiver.reload()
        XCTAssertTrue(r.receiver.menu(ctx).isEmpty)
        XCTAssertTrue(r.monitored.isEmpty)
        try await r.finish()
    }

    func testTemplatesPinnedCommandsAndStaleSelection() async throws {
        let r = Rig()
        let dir = try r.folder("Desktop")
        try await r.start([dir])
        let version = r.app.state.preferences.revision
        var config = r.app.state.preferences.clickMate.finder
        config.templates = [.init(id: "example", name: "Example", basename: "../escaped", suffix: "txt", contents: "ok")]
        do { try await r.app.send(.change(.finder(config, revision: version))); XCTFail() }
        catch { XCTAssertEqual(error as? BackendError, .invalidConfiguration) }
        config.templates[0].basename = "safe"
        config.pinnedBundleIDs = ["example.editor"]
        try await r.app.send(.change(.finder(config, revision: version)))
        try r.receiver.reload()
        let blank = FinderContext(directory: dir, selection: [], blank: true)
        let result = try await r.app.performFile(.menu("template:example", blank))
        let file = try XCTUnwrap(result.outputs.first)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "ok")
        let item = FinderContext(directory: dir, selection: [file], blank: false)
        r.effects.opening = {
            try r.receiver.submit("command:copyPOSIXPath", from: blank, sequence: r.receiver.sequence, current: blank)
            r.host.drain()
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertTrue(r.effects.copied.isEmpty)
        }
        _ = try await r.app.performFile(.menu("pinned:example.editor", item))
        r.effects.opening = nil
        for _ in 0..<50 where r.effects.copied.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(r.effects.copied, [dir.path])
        XCTAssertEqual(r.effects.opened, ["example.editor"])
        XCTAssertThrowsError(try r.receiver.submit("selection:cut", from: item,
                                                  sequence: r.receiver.sequence, current: blank))
        let stale = r.receiver.sequence
        try await r.app.send(.recheck)
        XCTAssertThrowsError(try r.receiver.submit("selection:cut", from: item, sequence: stale, current: item))
        try await r.finish()
    }

    func testFileTasksArchiveAndUndo() async throws {
        let r = Rig()
        let dir = try r.folder("Documents")
        try await r.start([dir])
        let blank = FinderContext(directory: dir, selection: [], blank: true)
        let created = try await r.app.performFile(.menu("template:md", blank))
        let again = try await r.app.performFile(.menu("template:md", blank))
        XCTAssertNotEqual(created.outputs, again.outputs)
        let file = try XCTUnwrap(created.outputs.first)
        try Data("before".utf8).write(to: file)
        let ctx = FinderContext(directory: dir, selection: [file], blank: false)
        let zip = try await r.app.performFile(.menu("command:compress", ctx))
        let url = try XCTUnwrap(zip.outputs.first)
        let entry = file.lastPathComponent
        _ = try await r.app.performFile(.replaceEntry(url, entry, Data("after".utf8), backup: true))
        let read = try await r.app.performFile(.readEntry(url, entry))
        XCTAssertEqual(read.contents, Data("after".utf8))
        do {
            _ = try await r.app.performFile(.replaceEntry(url, entry, Data(), backup: true,
                                                         expected: Data("before".utf8)))
            XCTFail()
        } catch { XCTAssertEqual(error as? BackendError, .changedEntry) }
        let unchanged = try await r.app.performFile(.readEntry(url, entry))
        XCTAssertEqual(unchanged.contents, read.contents)
        _ = try await r.app.performFile(.replaceEntry(url, entry, Data("latest".utf8), backup: true, expected: read.contents))
        let versions = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "bak" }
        XCTAssertEqual(versions.count, 2)
        let saved = try versions.map { try ZipArchiveEditor.readEntry(named: entry, from: ZipArchiveEditor.open($0)) }
        XCTAssertTrue(saved.contains(Data("before".utf8)))
        XCTAssertTrue(saved.contains(Data("after".utf8)))
        let update = r.host.update
        var refreshed = false
        r.host.update = { event in
            update?(event)
            if case .progress = event, !refreshed {
                refreshed = true
                do { try r.host.publish(r.app.state.preferences.clickMate) }
                catch { XCTFail() }
            }
        }
        let move = try await r.app.performFile(.menu("command:moveToNewFolder", ctx))
        r.host.update = update
        XCTAssertTrue(refreshed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let ticket = try XCTUnwrap(move.undoID)
        XCTAssertEqual(r.app.state.moves.first?.source, file)
        XCTAssertEqual(r.app.state.moves.first?.destination, move.outputs.first)
        _ = try await r.app.performFile(.menu("command:copyPOSIXPath", blank))
        XCTAssertEqual(r.app.state.moves.map(\.id), [ticket])
        try await r.app.send(.change(.feature(.finderCut, false)))
        XCTAssertEqual(r.app.state.moves.map(\.id), [ticket])
        _ = try await r.app.performFile(.undoMove(ticket))
        XCTAssertTrue(r.app.state.moves.isEmpty)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "before")
        do { _ = try await r.app.performFile(.undoMove(ticket)); XCTFail() } catch {}
        let duplicate = try await r.app.performFile(.menu("command:duplicateTimestamp", ctx))
        XCTAssertEqual(duplicate.outputs.count, 1)
        let pair = FinderContext(directory: dir, selection: [file, try XCTUnwrap(duplicate.outputs.first)], blank: false)
        let moved = try await r.app.performFile(.menu("command:moveToNewFolder", pair))
        let missing = try XCTUnwrap(moved.outputs.last)
        try FileManager.default.removeItem(at: missing)
        let restored = try await r.app.performFile(.undoMove(try XCTUnwrap(moved.undoID)))
        XCTAssertEqual(restored.outputs, [file])
        XCTAssertEqual(restored.failures, [missing])
        XCTAssertNotNil(restored.undoID)
        XCTAssertEqual(r.app.state.moves.first?.count, 1)
        let task = Task { @MainActor in try await r.app.performFile(.menu("command:compress", ctx)) }
        task.cancel()
        do { _ = try await task.value; XCTFail() } catch is CancellationError {}
        try await r.finish()
    }

    func testMoveRetryRechecksAccessIdentityAndOccupiedPaths() async throws {
        let rig = Rig()
        let dir = try rig.folder("Batch")
        try await rig.start([dir])
        let names = ["first", "occupied", "edited"]
        let files = names.map { dir.appendingPathComponent($0) }
        for file in files {
            try Data(file.lastPathComponent.utf8).write(to: file, options: .withoutOverwriting)
        }
        let context = FinderContext(directory: dir, selection: files, blank: false)
        let batch = try await rig.app.performFile(.menu("command:moveToNewFolder", context))
        let first = try XCTUnwrap(batch.undoID)
        XCTAssertEqual(batch.outputs.count, files.count)
        rig.volumes.readOnly = true
        let denied = try await rig.app.performFile(.undoMove(first))
        XCTAssertTrue(denied.outputs.isEmpty)
        let retry = try XCTUnwrap(rig.app.state.moves.first)
        XCTAssertTrue(retry.isRetry)
        XCTAssertNotEqual(first, retry.id)
        XCTAssertEqual(retry.items.map(\.issue), [.unavailable, .unavailable, .unavailable])

        rig.volumes.readOnly = false
        try Data("new occupant".utf8).write(to: files[1], options: .withoutOverwriting)
        // Same object, different length. A changed size alone is enough to stop.
        let changed = try XCTUnwrap(batch.outputs.last)
        let handle = try FileHandle(forWritingTo: changed)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(" elsewhere".utf8))
        try handle.close()
        let partial = try await rig.app.performFile(.undoMove(retry.id))
        XCTAssertEqual(partial.outputs, [files[0]])
        let remaining = try XCTUnwrap(rig.app.state.moves.first)
        XCTAssertEqual(remaining.items.map(\.source), Array(files.dropFirst()))
        XCTAssertEqual(remaining.items.map(\.issue), [.occupied, .changed])
        XCTAssertEqual(remaining.id, partial.undoID)
        do { _ = try await rig.app.performFile(.undoMove(retry.id)); XCTFail() }
        catch BackendError.staleOperation {}
        XCTAssertEqual(rig.app.state.moves.map(\.id), [remaining.id])
        let kept = dir.appendingPathComponent("kept")
        try FileManager.default.moveItem(at: files[1], to: kept)
        let again = try await rig.app.performFile(.undoMove(remaining.id))
        XCTAssertEqual(again.outputs, [files[1]])
        XCTAssertEqual(again.failures, [changed])
        XCTAssertEqual(rig.app.state.moves.first?.items.map(\.issue), [.changed])
        XCTAssertEqual(try String(contentsOf: kept, encoding: .utf8), "new occupant")
        XCTAssertEqual(try String(contentsOf: files[1], encoding: .utf8), "occupied")
        XCTAssertEqual(try String(contentsOf: changed, encoding: .utf8), "edited elsewhere")
        XCTAssertFalse(FileManager.default.fileExists(atPath: files[2].path))
        try await rig.finish()
    }

    func testTapFailureRemovesCutButPreservesFinderTools() async throws {
        let r = Rig()
        let dir = try r.folder("Desktop"), file = try r.folder("Desktop/example")
        try await r.start([dir])
        let ctx = FinderContext(directory: dir, selection: [file], blank: false)
        let old = r.receiver.sequence
        XCTAssertTrue(r.receiver.menu(ctx).contains { $0.token == "selection:cut" })
        let fail = try XCTUnwrap(r.io.tapFailed)
        fail()
        try await waitForEvent { r.app.state.failures[.clickMate(.finderCut)] == .unavailable }
        XCTAssertEqual(r.app.state.activeFeatures, [.finderTools])
        XCTAssertEqual(r.app.state.clickMate, .partial)
        XCTAssertGreaterThan(try XCTUnwrap(r.link.latest()).sequence, old)
        try r.receiver.reload()
        XCTAssertFalse(r.receiver.menu(ctx).contains { $0.token == "selection:cut" })
        XCTAssertThrowsError(try r.receiver.submit("selection:cut", from: ctx, sequence: old, current: ctx))
        _ = try await r.app.performFile(.menu("command:copyPOSIXPath", ctx))
        XCTAssertEqual(r.effects.copied, [file.path])
        try await r.app.send(.recheck)
        try r.receiver.reload()
        XCTAssertTrue(r.receiver.menu(ctx).contains { $0.token == "selection:cut" })
        try await r.finish()
    }

    func testCutFocusRaceDropsMoveWithoutStoppingListener() async throws {
        let r = Rig()
        let dir = try r.folder("Desktop")
        try await r.start([dir])
        let paste = KeyboardShortcut(keyCode: 9, modifiers: .command)
        r.io.urls = [dir]
        XCTAssertEqual(r.io.input?(.commandX), true)
        r.io.count += 1
        r.io.tick?()
        r.io.postError = .selection
        XCTAssertEqual(r.io.input?(paste), false)
        try await waitForEvent { r.app.state.lastError != nil || !r.cut.running }
        XCTAssertEqual(r.app.state.lastError, .selection)
        XCTAssertTrue(r.app.state.running.contains(.clickMate(.finderCut)))
        r.io.postError = nil
        XCTAssertEqual(r.io.input?(paste), false)
        XCTAssertEqual(r.io.input?(.commandX), true)
        r.io.count += 1
        r.io.tick?()
        XCTAssertEqual(r.io.input?(paste), true)
        XCTAssertEqual(r.io.posted, [false, false, true])
        try await r.finish()
    }

    func testContextAndKeyboardShareCutSession() async throws {
        let r = Rig()
        let dir = try r.folder("Desktop"), file = try r.folder("Desktop/example")
        try await r.start([dir])
        let ctx = FinderContext(directory: dir, selection: [file], blank: false)
        let paste = KeyboardShortcut(keyCode: 9, modifiers: .command)
        _ = try await r.app.performFile(.menu("selection:cut", ctx))
        r.io.urls = [dir]
        r.io.count += 1
        r.io.tick?()
        XCTAssertEqual(r.io.input?(paste), false)
        r.io.urls = [file]
        r.io.time = .milliseconds(349)
        r.io.tick?()
        XCTAssertEqual(r.io.input?(paste), true)
        XCTAssertEqual(r.io.posted, [false, true])
        XCTAssertEqual(r.io.input?(.commandX), true)
        r.io.count += 1
        r.io.tick?()
        r.io.count += 1
        XCTAssertEqual(r.io.input?(paste), false)
        XCTAssertEqual(r.io.input?(.commandX), true)
        r.io.time += .milliseconds(350)
        r.io.count += 1
        r.io.tick?()
        XCTAssertEqual(r.io.input?(paste), false)
        try await r.finish()
    }
}
