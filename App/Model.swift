import AppKit
import SwiftUI
import MicaBackend
import MicaCore
import UniformTypeIdentifiers

enum Page: Hashable {
    case home, general, permissions, shortcuts, wheel, autoQuit, badges, recovery
    case click, choose, folders, menu, screenshots, task
}

@MainActor
final class SettingsModel: ObservableObject {
    let backend: MicaBackend
    @Published private(set) var state: BackendState
    @Published var path: [Page] = []
    @Published var selected: UUID?
    @Published var problem: Words?
    @Published private(set) var captureProblem: Words?
    @Published var saving = false
    @Published var archives: [ArchiveDraft] = []
    var archiveRequest: UUID?
    @Published var copied: UUID?
    @Published var diagnostics: [UUID: DirectoryAccess] = [:]
    @Published private(set) var previousGrants: Set<MicaSetupRequirement> = []
    @Published private(set) var recordingConfirmed = false
    private var waitingForRecording = false
    var openWindow: () -> Void = {}
    var startSelection: (Bool) -> Void = { _ in }
    private var observation: Task<Void, Never>?
    private var lastSelection: UUID?
    private var lastTask: UUID?
    private(set) var removedFolder: (id: UUID, directory: URL, title: String)?
    var prefs: MicaPreferences { state.preferences }
    var page: Page { path.last ?? .home }
    var folders: [FolderGrant] { prefs.clickMate.finder.folders }
    var current: FolderGrant? { folders.first { $0.id == selected } ?? folders.first }
    var enabledTools: Bool { prefs.modules.clickMate && prefs.clickMate.features.finderTools }
    var activeTools: Bool { state.activeFeatures.contains(.finderTools) }
    var folderPage: Page { folders.isEmpty && removedFolder == nil ? .choose : .folders }

    init(_ backend: MicaBackend) {
        self.backend = backend
        state = backend.state
    }

    func start() async {
        let updates = backend.updates()
        observation = Task { [weak self] in
            for await snapshot in updates {
                guard let self, !Task.isCancelled else { break }
                self.accept(snapshot)
            }
        }
        do { accept(try await backend.send(.start)) }
        catch { accept(backend.state) }
    }

    func stop() async {
        observation?.cancel()
        _ = try? await backend.send(.shutdown)
    }

    private func accept(_ value: BackendState) {
        for need in MicaSetupRequirement.allCases where value.checked.status(for: need) == .satisfied && !previousGrants.contains(need) {
            previousGrants.insert(need)
        }
        if !value.activeFeatures.contains(.screenshots) {
            recordingConfirmed = false
            captureProblem = nil
        }
        let refresh = state.preferences.revision != value.preferences.revision ||
            state.finderCoverage != value.finderCoverage || state.running != value.running
        if state.undoID != value.undoID { trackRemoval(value) }
        state = value
        if refresh { diagnose() }
        if case let .selectArea(id) = value.capture, lastSelection != id {
            lastSelection = id
            startSelection(false)
        }
        if case let .finished(id, result) = value.file, id != lastTask {
            lastTask = id
            if let url = result.archiveURL, !result.entries.isEmpty {
                if let draft = archives.first(where: { $0.url == url }) {
                    if draft.original == nil {
                        draft.entries = result.entries
                        draft.entry = nil
                    }
                } else {
                    archives.insert(ArchiveDraft(url: url, entries: result.entries), at: 0)
                }
            }
            if !result.entries.isEmpty || result.undoID != nil || !result.failures.isEmpty {
                go(.task)
                openWindow()
            }
        }
    }

    func diagnose() {
        diagnostics = enabledTools ? ((try? backend.directoryAccessSnapshot()) ?? [:]) : [:]
        if !folders.contains(where: { $0.id == selected }) { selected = folders.first?.id }
    }

    func go(_ destination: Page) {
        if destination == .home { path.removeAll() }
        else if page != destination { path.append(destination) }
    }

    func back() {
        if !path.isEmpty { path.removeLast() }
    }

    func escape() {
        guard !saving else { return }
        if state.capture != .idle && page == .screenshots { capture(.cancel) }
        else { back() }
    }

    func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !saving else { return }
        saving = true
        problem = nil
        Task {
            defer { saving = false }
            let priorRetry = state.retryID
            do { try await operation() }
            catch {
                // Keep a newly issued backend retry together with its own
                // error. Picker and capture errors never borrow old tickets.
                if priorRetry == backend.state.retryID || backend.state.retryID == nil {
                    problem = Self.message(error)
                }
            }
            accept(backend.state)
        }
    }

    func send(_ action: BackendAction) {
        perform { [self] in
            let snapshot = try await backend.send(action)
            accept(snapshot)
            if case .recheck = action { diagnose() }
            if case .reloadPreferences = action {
                copied = nil
                diagnose()
            }
        }
    }

    func refresh() {
        guard state.started else { return }
        Task {
            do {
                let snapshot = try await backend.send(.recheck)
                accept(snapshot)
                if snapshot.finderCoverage == nil { diagnose() }
                if waitingForRecording {
                    waitingForRecording = false
                    if snapshot.activeFeatures.contains(.screenshots) {
                        recordingConfirmed = true
                        go(.permissions)
                    }
                }
            }
            catch { problem = Self.message(error) }
        }
    }

    func change(_ edit: Change) { send(.change(edit)) }

    func guide(_ need: MicaSetupRequirement) {
        if need == .folderAccess { go(folderPage) }
        else {
            perform { [self] in
                try await backend.send(.guide(need))
                waitingForRecording = need == .screenRecording
            }
        }
    }

    func modifyFinder(_ edit: (inout FinderSettings) -> Void) {
        var value = prefs.clickMate.finder
        edit(&value)
        change(.finder(value, revision: prefs.revision))
    }

    func displayPath(_ url: URL) -> String {
        #if MICA_ISOLATION
        return String(url.path.dropFirst(Isolation.root.path.count))
        #else
        return url.path
        #endif
    }

    func chooseFolders(replacing id: UUID? = nil) {
        guard enabledTools else { return }
        #if MICA_ISOLATION
        let urls = Isolation.urls
        guard !urls.isEmpty else { return }
        #else
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = id == nil
        picker.prompt = (id == nil ? Words.choose : Words.renew).text
        if let id { picker.directoryURL = folders.first { $0.id == id }?.directory.deletingLastPathComponent() }
        guard picker.runModal() == .OK else { return }
        let urls = picker.urls
        #endif
        perform { [self] in
            try await backend.selectFolders(urls, replacing: id)
            accept(backend.state)
            selected = id ?? folders.first { urls.contains($0.directory) }?.id ?? current?.id
            if page == .choose { back() }
            go(.folders)
        }
    }

    // Keep the nearest distinguishing parent(s) for names that collide.
    // Include the most recent removal so the remaining twin stays identifiable.
    func folderTitle(_ grant: FolderGrant, includeParent: Bool = false) -> String {
        let parts = displayPath(grant.directory).split(separator: "/")
        guard !parts.isEmpty else { return "/" }
        var others = folders.filter { $0.id != grant.id }.map(\.directory)
        if let removedFolder, removedFolder.id != grant.id { others.append(removedFolder.directory) }
        let paths = others.map { displayPath($0).split(separator: "/") }
        var length = min(includeParent ? 2 : 1, parts.count)
        while length < parts.count && paths.contains(where: { $0.suffix(length) == parts.suffix(length) }) {
            length += 1
        }
        return parts.suffix(length).joined(separator: "/")
    }

    // Follow the committed ticket, including retries. A fresh change or a
    // picker cancellation must never redirect a removal to the selected row.
    private func trackRemoval(_ value: BackendState) {
        guard let undo = value.settingUndo, undo.target == .folders else { removedFolder = nil; return }
        let next = value.preferences.clickMate.finder.folders
        if undo.isRedo, let removedFolder,
           next.contains(where: { $0.id == removedFolder.id && $0.directory == removedFolder.directory }) {
            copied = nil
            selected = removedFolder.id
            if page == .choose { back(); go(.folders) }
        } else if !undo.isRedo, next.count + 1 == folders.count,
                  let removed = folders.first(where: { old in !next.contains { $0.id == old.id } }),
                  folders.filter({ $0.id != removed.id }) == next {
            if removedFolder?.id != removed.id || removedFolder?.directory != removed.directory {
                removedFolder = (removed.id, removed.directory, folderTitle(removed, includeParent: true))
            }
            if copied == removed.id { copied = nil }
        } else {
            removedFolder = nil
        }
    }

    func removeFolder(_ id: UUID) {
        perform { [self] in try await backend.removeFolder(id) }
    }

    func copy(_ folder: FolderGrant) {
        copied = nil
        perform { [self] in
            _ = try await backend.performFile(.copyDirectory(folder.id))
            copied = folder.id
        }
    }

    func pickApp(_ receive: (String, String) -> Void) {
        #if MICA_ISOLATION
        if let app = Isolation.app { receive(app.0, app.1) }
        #else
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.directoryURL = FileManager.default.urls(for: .applicationDirectory, in: .localDomainMask).first
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do { receive(try MicaBackend.applicationID(at: url), FileManager.default.displayName(atPath: url.path)) }
        catch { problem = Self.message(error) }
        #endif
    }

    func appInfo(_ id: String) -> (String, NSImage?) {
        #if MICA_ISOLATION
        return (Isolation.name(id), nil)
        #else
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return (id,nil) }
        return (FileManager.default.displayName(atPath: url.path), NSWorkspace.shared.icon(forFile: url.path))
        #endif
    }

    func capture(_ action: CaptureAction) {
        Task { await runCapture(action) }
    }

    // The original preview is still available after a failed output. Keep
    // its retry separate from permission checks and preference retries.
    func runCapture(_ action: CaptureAction) async {
        captureProblem = nil
        do { try await backend.capture(action) }
        catch BackendError.cancelled { return }
        catch { captureProblem = Self.message(error) }
    }

    static func message(_ error: Error) -> Words {
        guard let e = error as? BackendError else { return .failed }
        switch e {
        case .corruptPreferences, .readFailed, .invalidSnapshot: return .loadError
        case .newerSchema: return .future
        case .saveFailed: return .saveError
        case .saveBusy: return .saveBusy
        case .staleOperation, .staleCommand: return .stale
        case .missingContainer: return .container
        case .notStarted, .setup: return .notReady
        case .invalidConfiguration: return .invalid
        case .shortcutConflict: return .conflict
        case .registration: return .registration
        case .recoveryPending: return .pendingRestore
        case .incompatible: return .incompatible
        case .offline: return .offline
        case .wrongVolume: return .wrongVolume
        case .staleBookmark: return .expired
        case .outsideGrant: return .noAccess
        case .readOnly: return .readOnly
        case .archiveBusy: return .archiveBusy
        case .archiveMissing: return .archiveMissing
        case .archiveChanged: return .archiveChanged
        case .changedEntry: return .changedEntry
        case .clipboard: return .clipError
        case .selection: return .selection
        case .timeout: return .timeout
        case .capture: return .captureError
        case .captureSave: return .captureSaveError
        case .cancelled: return .cancelled
        case .fileOperation: return .fileError
        case .unavailable: return .unavailable
        }
    }
}

extension MicaSetupRequirement {
    var label: Words {
        switch self {
        case .accessibility: .ax
        case .fullDiskAccess: .disk
        case .screenRecording: .screen
        case .folderAccess: .folderAccess
        case .finderExtension: .finderExtension
        }
    }
}
