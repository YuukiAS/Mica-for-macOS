import AppKit
import MicaCore
import NoBadgeCore

@MainActor
final class MissingFinderContainer: FeatureService {
    func start(_ preferences: MicaPreferences,
               report: @escaping @MainActor @Sendable (ServiceEvent) -> Void) async throws {
        throw BackendError.missingContainer
    }
    func stop() async throws {}
}

extension MicaBackend {
    // The app target supplies its signed container. There is deliberately no
    // fallback to a standalone app, standard defaults, or a public temp folder.
    public static func production(supportDirectory: URL, groupContainer: URL?) throws -> MicaBackend {
        guard supportDirectory.isFileURL else {
            throw BackendError.invalidConfiguration
        }
        let focus = DiskFocus(directory: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/DoNotDisturb/DB"))
        let folders = Folders(MacFolders())
        let setup = MacSetup(diskReady: { focus.accessible }, folderReady: folders.available)
        let badges = try BadgeCoordinator(platform: .current(),
            store: FileNotificationStore(url: FileNotificationStore.currentURL),
            journal: FileJournalStore(url: supportDirectory.appendingPathComponent("NoBadge/session.json")),
            refresher: UserNotificationRefresher(), focus: focus, delay: .milliseconds(500), interval: 10)
        let start = ContinuousClock.now
        let cut = CutService(MacCutIO(), schedule: MacWindows.after, now: { start.duration(to: .now) })
        let host: any FeatureService
        if let groupContainer, groupContainer.isFileURL,
           groupContainer.standardizedFileURL != supportDirectory.standardizedFileURL {
            host = FinderHost(channel: SharedChannel(groupContainer), folders: folders, cut: cut, effects: MacFinderEffects())
        } else {
            host = MissingFinderContainer()
        }
        return MicaBackend(store: FileMicaPreferencesStore(fileURL: supportDirectory.appendingPathComponent("settings.json")),
            setup: setup, wheel: MacWheel(), autoQuit: AutoQuitService(MacWindows(), schedule: MacWindows.after),
            badges: badges, finder: host, cut: cut, screenshots: CaptureService(MacCapture()))
    }

    public static var menuCommandIDs: [String] { ["cut"] + MenuCommand.allCases.map(\.rawValue) }

    public static var defaultTemplates: [FinderTemplate] {
        FileTemplate.defaults.map {
            FinderTemplate(id: $0.id, name: $0.displayName, basename: $0.defaultBasename,
                           suffix: $0.fileExtension, contents: $0.contents)
        }
    }

    public static func shortcutLabel(_ shortcut: ClickMateKeyboardShortcut) -> String {
        KeyboardShortcut(keyCode: shortcut.keyCode, modifiers: .init(rawValue: shortcut.modifiers.rawValue)).displayString
    }

    public static func applicationID(at bundle: URL) throws -> String {
        guard bundle.isFileURL, bundle.pathExtension == "app", let id = Bundle(url: bundle)?.bundleIdentifier,
              !id.isEmpty else { throw BackendError.invalidConfiguration }
        return id
    }

    private func host() throws -> FinderHost {
        guard !(services[.clickMate(.finderTools)] is MissingFinderContainer) else { throw BackendError.missingContainer }
        guard state.started, let host = services[.clickMate(.finderTools)] as? FinderHost else {
            throw BackendError.notStarted
        }
        return host
    }

    public func selectFolders(_ urls: [URL], replacing id: UUID? = nil) async throws {
        let p = state.preferences
        guard p.modules.clickMate, p.clickMate.features.finderTools else { throw BackendError.notStarted }
        var settings = p.clickMate.finder
        settings.folders = try host().folders.selecting(urls, in: settings.folders, replacing: id)
        try await send(.change(.finder(settings, revision: p.revision)))
    }

    public func removeFolder(_ id: UUID) async throws {
        let p = state.preferences
        var settings = p.clickMate.finder
        guard settings.folders.contains(where: { $0.id == id }) else { throw BackendError.staleOperation }
        settings.folders.removeAll { $0.id == id }
        try await send(.change(.finder(settings, revision: p.revision)))
    }

    public func directoryAccess(_ url: URL) throws -> DirectoryAccess {
        try directoryAccess(url, monitored: state.finderCoverage?.monitored ?? [])
    }

    public func directoryAccessSnapshot() throws -> [UUID: DirectoryAccess] {
        let p = state.preferences
        guard p.modules.clickMate, p.clickMate.features.finderTools else { throw BackendError.notStarted }
        return try host().folders.snapshot(p.clickMate.finder, monitored: state.finderCoverage?.monitored ?? [])
    }

    public func directoryAccess(_ url: URL, monitored: Set<URL>) throws -> DirectoryAccess {
        let p = state.preferences
        guard p.modules.clickMate, p.clickMate.features.finderTools else { throw BackendError.notStarted }
        return try host().folders.diagnose(url, settings: p.clickMate.finder, monitored: monitored)
    }

    public func performFile(_ request: FileRequest, id: UUID = UUID()) async throws -> FileResult {
        guard state.running.contains(.clickMate(.finderTools)) else { throw BackendError.notStarted }
        return try await host().execute(request, id: id)
    }

    public var previewImage: CGImage? {
        (services[.clickMate(.screenshots)] as? CaptureService)?.preview
    }

    public func cancelFile(_ id: UUID) throws { try host().cancel(id) }

    @discardableResult
    public func capture(_ action: CaptureAction) async throws -> CaptureState {
        guard state.running.contains(.clickMate(.screenshots)),
              let service = services[.clickMate(.screenshots)] as? CaptureService else {
            throw BackendError.notStarted
        }
        if case .cancel = action { return try await service.run(action) }
        guard setup.status(.screenRecording, preferences: state.preferences) == .satisfied else {
            try await send(.recheck)
            throw BackendError.setup(.screenRecording)
        }
        do { return try await service.run(action) }
        catch { throw error as? BackendError ?? .capture }
    }
}
