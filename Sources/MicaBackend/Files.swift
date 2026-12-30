import AppKit
import Foundation
import MicaCore

public enum FileRequest: Sendable {
    case menu(String, FinderContext)
    case copyDirectory(UUID)
    case readEntry(URL, String)
    case replaceEntry(URL, String, Data, backup: Bool, expected: Data? = nil)
    case undoMove(UUID)
}

public struct FileResult: Sendable {
    public internal(set) var outputs: [URL] = []
    public internal(set) var archiveURL: URL?
    public internal(set) var entries: [String] = []
    public internal(set) var contents: Data?
    public internal(set) var failures: [URL] = []
    public internal(set) var undoID: UUID?
    public internal(set) var cancelled = false
    var receipt: FileActions.MoveReceipt?
    var text: String?
}

public enum FileUpdate: Sendable {
    case progress(UUID, completed: Int64, total: Int64)
    case finished(UUID, FileResult)
    case failed(UUID, BackendError)
}

public struct PendingMove: Sendable, Identifiable {
    public enum Issue: Sendable { case occupied, changed, unavailable }

    public struct Item: Sendable, Identifiable {
        public let source: URL
        public let destination: URL
        public let issue: Issue?
        public var id: URL { destination }
    }

    public let id: UUID
    public let items: [Item]
    public let isRetry: Bool
    public var count: Int { items.count }
    public var source: URL { items[0].source }
    public var destination: URL { items[0].destination }
}

@MainActor
protocol FinderEffects {
    func copy(_ text: String) throws
    func open(_ urls: [URL], with bundle: String) async throws
    func reveal(_ urls: [URL]) throws
    func toggleHidden() throws
}

struct MacFinderEffects: FinderEffects {
    func copy(_ text: String) throws {
        let board = NSPasteboard.general
        board.clearContents()
        guard board.setString(text, forType: .string) else { throw BackendError.clipboard }
    }

    func open(_ urls: [URL], with bundle: String) async throws {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { throw BackendError.unavailable }
        _ = try await NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: .init())
    }

    func reveal(_ urls: [URL]) throws {
        guard let first = urls.first else { throw BackendError.selection }
        NSWorkspace.shared.activateFileViewerSelecting([first.deletingLastPathComponent()])
    }

    func toggleHidden() throws {
        // Use Finder's own toggle. Never restart Finder or edit its defaults.
        guard let finder = NSWorkspace.shared.frontmostApplication, finder.bundleIdentifier == "com.apple.finder"
        else { throw BackendError.selection }
        guard CGPreflightPostEventAccess() else { throw BackendError.setup(.accessibility) }
        let events = FinderCutKeyEvents.make(keyCode: 47, modifiers: [.maskCommand, .maskShift])
        guard events.count == 2 else { throw BackendError.unavailable }
        events.forEach { $0.postToPid(finder.processIdentifier) }
    }
}

private enum FileWork: Sendable {
    case create(FileTemplate, URL)
    case batch(MenuCommand, [URL])
    case restore(FileActions.MoveReceipt, Set<URL>)
    case archive(URL, String?, Data?, Bool, Data?)

    func run(progress: @escaping @Sendable (Int64, Int64) -> Void) throws -> FileResult {
        try Task.checkCancellation()
        var result = FileResult()
        func finish(_ batch: FileActions.BatchResult) {
            result.outputs = batch.successes.compactMap(\.destinationURL)
            result.failures = batch.failures.map(\.sourceURL)
            result.receipt = batch.moveReceipt
            result.cancelled = batch.wasCancelled
        }
        switch self {
        case let .create(template, directory):
            result.outputs = [try FileCreator.createFile(from: template, in: directory)]
        case let .restore(receipt, permitted):
            finish(FileActions.restoreMovedItems(receipt, permitted: { permitted.contains($0) },
                                                 isCancelled: { Task.isCancelled }))
        case let .archive(url, entry, data, backup, expected):
            result.archiveURL = url
            let archive = try ZipArchiveEditor.open(url)
            if let entry {
                guard let item = archive.entries.first(where: { $0.name == entry }),
                      item.uncompressedSize <= ZipArchiveEditor.maximumEntryBytes else { throw BackendError.fileOperation }
                if let data {
                    guard data.count <= ZipArchiveEditor.maximumEntryBytes else { throw BackendError.fileOperation }
                    try Task.checkCancellation()
                    if let expected {
                        let current = try ZipArchiveEditor.readEntry(named: entry, from: archive)
                        guard current == expected else { throw BackendError.changedEntry }
                    }
                    try Task.checkCancellation()
                    try ZipArchiveEditor.replaceEntry(named: entry, with: data, in: archive, createBackup: backup)
                    result.outputs = [url]
                } else { result.contents = try ZipArchiveEditor.readEntry(named: entry, from: archive) }
            } else { result.entries = archive.entries.map(\.name) }
        case let .batch(command, urls):
            var completed: Int64 = 0
            let tick: (FileActions.ItemResult) -> Void = { _ in
                completed += 1
                progress(completed, Int64(urls.count))
                #if MICA_ISOLATION
                // Pause this worker after a real move, with its undo receipt
                // already recorded. The main actor can still stop or cancel it.
                if command == .moveToNewFolder, completed == 1,
                   ProcessInfo.processInfo.environment["MICA_INSPECT"] == "soak" {
                    let deadline = ContinuousClock.now + .seconds(8)
                    while !Task.isCancelled && ContinuousClock.now < deadline {
                        Thread.sleep(forTimeInterval: 0.02)
                    }
                }
                #endif
            }
            switch command {
            case .duplicateTimestamp:
                finish(FileActions.duplicateBatch(urls: urls, isCancelled: { Task.isCancelled }, didProcess: tick))
            case .createAlias:
                finish(FileActions.createAliasBatch(urls: urls, isCancelled: { Task.isCancelled }, didProcess: tick))
            case .moveToNewFolder:
                finish(FileActions.moveToNewFolderBatch(urls: urls, isCancelled: { Task.isCancelled }, didProcess: tick))
            case .compress:
                result.outputs = [try FileCompressor.compress(urls: urls, isCancelled: { Task.isCancelled }) { stage in
                    switch stage.stage {
                    case .compressing: progress(0, 3)
                    case .validating: progress(1, 3)
                    case .publishing: progress(2, 3)
                    }
                }]
            case .sha256, .sha1, .md5:
                let algorithm: HashAlgorithm = command == .sha256 ? .sha256 : command == .sha1 ? .sha1 : .md5
                let hashes = try FileHasher.hashResult(for: urls, algorithm: algorithm,
                    isCancelled: { Task.isCancelled }, progress: { progress($0.completedBytes, $0.totalBytes) })
                result.failures = hashes.items.filter { !$0.succeeded }.map(\.source)
                if !hashes.successfulText.isEmpty { result.text = hashes.successfulText }
            case .metadata: result.text = FileActions.metadataSummary(urls: urls)
            case .imageDimensions: result.text = FileActions.imageDimensions(urls: urls)
            default: throw BackendError.invalidConfiguration
            }
        }
        return result
    }
}

@MainActor
final class FinderHost: FeatureService {
    let channel: any FinderChannel
    let folders: Folders
    let cut: CutService
    let effects: any FinderEffects
    private var active: FinderSnapshot?
    // Publication sequence invalidates incoming menu commands, not an
    // already accepted move. Only ending this service invalidates the worker.
    private var lifetime = UUID()
    private var cancelWatch: Cancel?
    private var worker: Task<FileResult, Error>?
    private var current: UUID?
    private var receipts: [UUID: FileActions.MoveReceipt] = [:]
    #if MICA_ISOLATION
    var unfinished: Int {
        [current != nil, worker != nil, drainTask != nil].filter { $0 }.count + receipts.count
    }
    #endif
    private var pending: [PendingMove] = []
    var movesChanged: (([PendingMove]) -> Void)?
    private var drainTask: Task<Void, Never>?
    private var dirty = false
    private var report: (@MainActor @Sendable (ServiceEvent) -> Void)?
    var update: ((FileUpdate) -> Void)?
    var coverageChanged: ((FinderCoverage?) -> Void)?

    init(channel: any FinderChannel, folders: Folders, cut: CutService, effects: any FinderEffects) {
        self.channel = channel
        self.folders = folders
        self.cut = cut
        self.effects = effects
    }

    func syncCut(_ config: ClickMateConfiguration) throws {
        if active?.cut != (config.features.finderCut && cut.running) { try publish(config) }
    }

    func publish(_ config: ClickMateConfiguration?) throws {
        let previous = try channel.latest()
        if config == nil, previous?.enabled != true { return }
        let previousID = previous?.sequence ?? 0
        guard previousID < .max else { throw BackendError.incompatible }
        let new = FinderSnapshot(sequence: previousID + 1, enabled: config != nil,
                                 cut: config?.features.finderCut == true && cut.running,
                                 settings: config?.finder ?? FinderSettings(),
                                 order: config?.migration.menuCommandIDs ?? [])
        try channel.publish(new)
        active = new.enabled ? new : nil
        coverageChanged?(nil)
    }

    func start(_ preferences: MicaPreferences, report: @escaping @MainActor @Sendable (ServiceEvent) -> Void) async throws {
        self.report = report
        try publish(preferences.clickMate)
        cancelWatch = try channel.watch { [weak self] in self?.drain() }
        drain()
    }

    func stop() async throws {
        lifetime = UUID()
        active = nil
        report = nil
        cancelWatch?()
        cancelWatch = nil
        drainTask?.cancel()
        worker?.cancel()
        _ = await worker?.result
        await drainTask?.value
        // Retain session undo on reconfiguration. Restoration always checks
        // the current grants and the fingerprints of the moved items again.
        try publish(nil)
    }

    func drain() {
        dirty = true
        // Leave incoming files unclaimed while a settings operation is in
        // progress. Its completion schedules another drain.
        guard drainTask == nil, current == nil, active != nil else { return }
        drainTask = Task { [weak self] in
            guard let self else { return }
            defer { self.drainTask = nil }
            while self.dirty && !Task.isCancelled && self.current == nil {
                self.dirty = false
                do {
                    self.coverageChanged?(try self.channel.coverage())
                    for message in try self.channel.drain() {
                        guard let active = self.active, message.sequence == active.sequence,
                              (0...30).contains(-message.created.timeIntervalSinceNow) else {
                            self.update?(.failed(message.id, .staleCommand))
                            continue
                        }
                        do { _ = try await self.execute(.menu(message.token, message.context), id: message.id) }
                        catch { if Task.isCancelled { return } }
                    }
                } catch { self.report?(.failed(.fileOperation)); return }
            }
        }
    }

    func cancel(_ id: UUID) {
        if current == id { worker?.cancel() }
    }

    func execute(_ request: FileRequest, id: UUID) async throws -> FileResult {
        guard let active, current == nil, try channel.latest() == active else {
            if current == nil, self.active != nil { update?(.failed(id, .staleCommand)) }
            throw BackendError.staleCommand
        }
        try Task.checkCancellation()
        let session = lifetime
        do { return try await perform(request, id: id, active: active, session: session) }
        catch {
            let failure = error as? BackendError ?? .fileOperation
            if self.lifetime == session && self.active != nil { update?(.failed(id, failure)) }
            throw failure
        }
    }

    private func perform(_ request: FileRequest, id: UUID, active: FinderSnapshot, session: UUID) async throws -> FileResult {
        current = id
        update?(.progress(id, completed: 0, total: 0))
        defer {
            current = nil
            worker = nil
            if dirty { drain() }
        }
        let resolved = folders.resolve(active.settings.folders)
        defer { resolved.opened.forEach { $0.1.close() } }
        func check(_ url: URL, write: Bool = false) throws {
            let access = folders.access(url, scopes: resolved.opened, monitored: [])
            guard access.readable else { throw access.problem ?? BackendError.outsideGrant }
            if write && !access.writable { throw BackendError.readOnly }
        }
        let work: FileWork?
        func archive(_ url: URL, _ name: String?, _ data: Data?, _ backup: Bool, expected: Data? = nil) throws -> FileWork {
            try check(url, write: data != nil)
            try check(url.deletingLastPathComponent(), write: data != nil)
            guard ["zip", "jar"].contains(url.pathExtension.lowercased()),
                  !active.settings.hidden.contains("editArchive") else { throw BackendError.invalidConfiguration }
            return .archive(url, name, data, backup, expected)
        }
        switch request {
        case .copyDirectory(let grantID):
            guard let match = resolved.opened.first(where: { $0.0.id == grantID }) else {
                throw resolved.issues[grantID] ?? BackendError.outsideGrant
            }
            try check(match.1.directory)
            try effects.copy(match.1.directory.path)
            work = nil
        case .readEntry(let url, let entry): work = try archive(url, entry, nil, false)
        case let .replaceEntry(url, entry, data, backup, expected):
            work = try archive(url, entry, data, backup, expected: expected)
        case .undoMove(let ticket):
            guard let receipt = receipts[ticket] else { throw BackendError.staleOperation }
            var permitted = Set<URL>()
            for entry in receipt.entries {
                do {
                    try check(entry.destinationURL)
                    try check(entry.destinationURL.deletingLastPathComponent(), write: true)
                    try check(entry.sourceURL.deletingLastPathComponent(), write: true)
                    permitted.insert(entry.destinationURL)
                } catch { continue }
            }
            work = .restore(receipt, permitted)
        case let .menu(raw, context):
            guard let token = FinderCommandToken(rawValue: raw),
                  active.menu(context, writable: true).contains(where: { $0.token == raw }) else {
                throw BackendError.staleCommand
            }
            try check(context.directory)
            for url in context.selection { try check(url) }
            let destination = context.baseline.destinationDirectory ?? context.directory
            switch token {
            case .template(let templateID):
                try check(destination, write: true)
                guard let template = active.settings.fileTemplates.first(where: { $0.id == templateID }) else {
                    throw BackendError.invalidConfiguration
                }
                work = .create(template, destination)
            case .pinnedApplication(let bundle):
                try await effects.open(context.selection.isEmpty ? [context.directory] : context.selection, with: bundle)
                work = nil
            case .cutSelection:
                try cut.begin(context.baseline.cutSelection)
                work = nil
            case .command(let command):
                let urls = context.baseline.urls(for: command)
                switch command {
                case .copyPOSIXPath, .copyFileURL, .copyShellPath, .copyFilename, .copyBasename, .copyExtension, .copyParentPath:
                    try effects.copy(PathFormatter.format(urls, as: command))
                    work = nil
                case .editArchive: work = try archive(urls[0], nil, nil, false)
                case .toggleHiddenFiles: try effects.toggleHidden(); work = nil
                case .revealParent: try effects.reveal(urls); work = nil
                case .openTerminal, .openITerm, .openVSCode, .openCursor, .openBBEdit, .openSublime:
                    guard let bundle = command.applicationBundleIdentifier else { throw BackendError.unavailable }
                    try check(destination)
                    try await effects.open([.openITerm, .openTerminal].contains(command) ? [destination] : urls, with: bundle)
                    work = nil
                case .newFile: throw BackendError.invalidConfiguration
                default:
                    if [.duplicateTimestamp, .createAlias, .moveToNewFolder, .compress].contains(command) {
                        for url in urls { try check(url.deletingLastPathComponent(), write: true) }
                    }
                    work = .batch(command, urls)
                }
            }
        }
        var result = FileResult()
        if let work {
            let emit: @Sendable (Int64, Int64) -> Void = { [weak self] done, total in
                Task { @MainActor in
                    if self?.current == id, self?.lifetime == session && self?.active != nil { self?.update?(.progress(id, completed: done, total: total)) }
                }
            }
            let task = Task.detached(priority: .utility) { try work.run(progress: emit) }
            worker = task
            do {
                result = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            } catch is CancellationError { throw BackendError.cancelled }
            catch {
                if FileAccessFailure(error).isPermissionDenied { throw BackendError.readOnly }
                throw error as? BackendError ?? .fileOperation
            }
            // A batch may have moved some files before cancellation. Preserve
            // the receipt even when its progress stream has already closed.
            let restoring: Bool
            if case .undoMove(let ticket) = request {
                restoring = true
                receipts[ticket] = nil
                pending.removeAll { $0.id == ticket }
            } else { restoring = false }
            if let receipt = result.receipt, !receipt.entries.isEmpty {
                let ticket = UUID()
                receipts[ticket] = receipt
                // The replacement ticket and its UI describe exactly the same
                // remaining entries. A later batch must not retarget a retry.
                let items = receipt.entries.map {
                    PendingMove.Item(source: $0.sourceURL, destination: $0.destinationURL, issue: $0.issue)
                }
                pending.insert(.init(id: ticket, items: items, isRetry: restoring), at: 0)
                result.undoID = ticket
            }
            movesChanged?(pending)
            guard self.lifetime == session && self.active != nil else { throw BackendError.staleCommand }
            if let text = result.text, !task.isCancelled { try effects.copy(text) }
        }
        guard self.lifetime == session && self.active != nil else { throw BackendError.staleCommand }
        update?(.finished(id, result))
        return result
    }
}
