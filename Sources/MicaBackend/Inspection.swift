#if DEBUG || MICA_ISOLATION
import Foundation
import CoreGraphics
import MicaCore
import NoBadgeCore

// Isolated port for the real feature lifecycle and packet pipeline. No
// workspace, CGEvent, event tap or system permission queries.
@MainActor
public final class WheelInspection: WheelPort {
    private var pipeline: WheelPipeline?
    private var interrupted: Callback?
    private var prior: Callback?
    public var allowed = false
    public var failStart = false
    public private(set) var checks = 0
    public private(set) var starts = 0
    public private(set) var requests: [CtrlWheelOutputRequest] = []
    public private(set) var events: [Bool] = []

    public init() {}
    public func service() -> any FeatureService { MacWheel(self) }

    var canPost: Bool { checks += 1; return allowed }
    func start(interrupted: @escaping Callback) async throws {
        guard !failStart else { throw BackendError.unavailable }
        starts += 1
        pipeline = WheelPipeline()
        self.interrupted = interrupted
    }
    func stop() async {
        pipeline?.stop()
        pipeline = nil
        if let interrupted { prior = interrupted }
        interrupted = nil
    }

    public func interrupt(late: Bool = false) {
        if late { prior?(); return }
        pipeline?.stop()
        interrupted?()
    }

    public func send(_ sample: CtrlWheelSample, inverted: Bool = false, destination: Int64 = 0,
                     release: Bool = false) -> Bool {
        guard let pipeline else { return false }
        return pipeline.handle(sample, inverted: inverted, destination: destination, current: {
            (sample.controlActive && !release, sample.processIdentifier, sample.bundleIdentifier)
        }) { request in
            guard pipeline.submit(request, make: { _, down, flags in
                flags == .maskCommand ? down : nil
            }, send: { down, _ in events.append(down) }) else { return false }
            requests.append(request)
            return true
        }
    }
}

// Only the source of process snapshots and time is synthetic. Requests are
// recorded and refused so the same process can reopen without being killed.
@MainActor
public final class AutoQuitInspection: WindowSource {
    private var windows: [ProcessKey: Bool] = [:]
    private var workspace: Callback?
    private var observers: [ProcessKey: Callback] = [:]
    private var timers: [UUID: (due: Int, fire: Callback)] = [:]
    private var now = 0
    public private(set) var requests: [AutoQuitProcessKey] = []
    public var watching: Set<AutoQuitProcessKey> { Set(observers.keys) }
    #if MICA_ISOLATION
    public var timerCount: Int { timers.count }
    #endif
    public var stopped: Bool { workspace == nil && observers.isEmpty && timers.isEmpty }

    public init() {}
    public func service() -> any FeatureService { AutoQuitService(self, schedule: schedule) }

    public func window(_ key: AutoQuitProcessKey, open: Bool) {
        if windows.updateValue(open, forKey: key) == nil { workspace?() }
        else { observers[key]?() }
    }

    public func exitProcess(_ key: AutoQuitProcessKey) {
        windows[key] = nil
        workspace?()
    }

    public func advance(_ milliseconds: Int) {
        now += milliseconds
        for id in timers.filter({ $0.value.due <= now }).keys {
            timers.removeValue(forKey: id)?.fire()
        }
    }

    private func schedule(_ ms: Int, _ fire: @escaping Callback) -> Cancel {
        let id = UUID()
        timers[id] = (now + ms, fire)
        return { [weak self] in self?.timers[id] = nil }
    }

    func processes() -> Set<ProcessKey> { Set(windows.keys) }
    func changes(_ notify: @escaping Callback) -> Cancel {
        workspace = notify
        return { [weak self] in self?.workspace = nil }
    }
    func watch(_ key: ProcessKey, _ notify: @escaping Callback) throws -> Cancel {
        observers[key] = notify
        return { [weak self] in self?.observers[key] = nil }
    }
    func snapshot(_ key: ProcessKey) throws -> AutoQuitProcessSnapshot {
        guard let open = windows[key] else { throw BackendError.invalidSnapshot }
        return .init(key: key, windows: open ? [.init(identifier: "document")] : [])
    }
    func terminate(_ key: ProcessKey) -> Bool { requests.append(key); return false }
}

// Debug adapter for the isolated host. The receiver and the host still exchange
// versioned files, and use the production scope resolver and command validation.
@MainActor
public final class Inspection: FolderSystem, FinderEffects, CutIO, CaptureIO {
    private let root: URL
    #if MICA_ISOLATION
    public static var afterPreferenceComparison: (() throws -> Void)?
    #endif
    private var receiver: FinderReceiver?
    public var failures: [URL: BackendError] = [:]
    public private(set) var copied: String?
    public private(set) var outputCount = 0

    public init(root: URL) { self.root = root.resolvingSymlinksInPath() }

    public func backend(store: FileMicaPreferencesStore, setup: any SystemSetup,
                        wheel: any FeatureService, autoQuit: any FeatureService,
                        badges: any BadgeService) throws -> MicaBackend {
        let link = SharedChannel(root)
        let folders = Folders(self)
        let receiver = FinderReceiver(channel: link, folders: folders) { _ in }
        try receiver.start()
        self.receiver = receiver
        let cut = CutService(self, schedule: { _, _ in {} }, now: { .zero })
        return MicaBackend(store: store, setup: setup, wheel: wheel, autoQuit: autoQuit,
            badges: badges, finder: FinderHost(channel: link, folders: folders, cut: cut, effects: self),
            cut: cut, screenshots: CaptureService(self))
    }

    public func stop() { receiver?.stop(); receiver = nil }

    #if MICA_ISOLATION
    // Controlled interleavings for the isolated ZIP worker only.
    nonisolated static func archiveCheckpoint(_ url: URL, at stage: String) throws {
        guard ProcessInfo.processInfo.environment["MICA_INSPECT"] == "archive",
              let phase = CommandLine.arguments.last else { return }
        let dir = url.deletingLastPathComponent()
        let signal: String, awaitSignal: String
        switch (stage, phase) {
        case ("before-lock", "delayed"):
            // Keep the old descriptor until the first writer has replaced the path.
            (signal, awaitSignal) = ("resume", "published")
        case ("before-copy", "early"), ("before-copy", "occupied"),
             ("before-replace", "owner"), ("before-replace", "moved"),
             ("before-replace", "replaced"), ("before-replace", "inplace"):
            (signal, awaitSignal) = ("ready", "resume")
        default: return
        }
        try Data().write(to: dir.appendingPathComponent(signal), options: .withoutOverwriting)
        let deadline = ContinuousClock.now + .seconds(12)
        while !FileManager.default.fileExists(atPath: dir.appendingPathComponent(awaitSignal).path) {
            guard ContinuousClock.now < deadline else { throw BackendError.timeout }
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    public func submitSelection(_ token: String, in directory: URL, items: [URL]) throws {
        guard let receiver else { throw BackendError.notStarted }
        try receiver.reload()
        let context = FinderContext(directory: directory, selection: items, blank: false)
        try receiver.submit(token, from: context, sequence: receiver.sequence, current: context)
    }
    #endif

    // Drive the normal coordinator and journal without user defaults, live
    // Focus files, a system watcher or the notification daemon.
    private struct Focus: FocusSource {
        let granted: @MainActor () -> Bool
        func checkAccess() throws {
            if !granted() { throw BackendError.setup(.fullDiskAccess) }
        }
        func read() throws -> FocusObservation {
            let record = #"{"assertionDetails":{"assertionDetailsModeIdentifier":"work"}}"#
            return FocusDecoder.decode(assertions: Data(
                #"{"header":{"version":8},"data":[{"storeAssertionRecords":[\#(record)]}]}"#.utf8))
        }
        func observe(_ callback: @escaping Callback) throws -> Cancel { {} }
    }

    private actor Refresh: DaemonRefreshing {
        private(set) var count = 0
        func refresh() { count += 1 }
    }

    private let refresh = Refresh()
    public var badgeRefreshes: Int { get async { await refresh.count } }
    private var notificationFile: URL { root.appendingPathComponent("synthetic.plist") }

    public func badgeFlags() throws -> [Int64] {
        try NotificationSnapshot(data: Data(contentsOf: notificationFile)).records.map(\.flags)
    }

    public func badgeService(seed: Bool, granted: @escaping @MainActor () -> Bool) throws -> any BadgeService {
        if seed {
            let apps: [[String: Any]] = [["bundle-id": "a", "flags": 7], ["bundle-id": "b", "flags": 5],
                                         ["bundle-id": "c", "flags": 15]]
            try PropertyListSerialization.data(fromPropertyList: ["apps": apps, "version": 1],
                format: .binary, options: 0).write(to: notificationFile, options: .withoutOverwriting)
        }
        return try BadgeCoordinator(platform: .init(version: .init(majorVersion: 27, minorVersion: 0, patchVersion: 0),
                                                     build: "26A434", architecture: "arm64"),
            store: FileNotificationStore(url: notificationFile, usePreferencesService: false, useContainerPreferences: false),
            journal: FileJournalStore(url: root.appendingPathComponent("NoBadge/session.json")),
            refresher: refresh, focus: Focus(granted: granted), delay: .zero, interval: 0)
    }

    func grant(_ directory: URL, id: UUID) throws -> FolderGrant {
        let info = try inspect(directory)
        guard info.readable else { throw BackendError.outsideGrant }
        // Only a fresh bookmark repairs a stale grant.
        return FolderGrant(id: id, directory: directory, volume: info.volume, bookmark: Data([1]))
    }
    func open(_ grant: FolderGrant) throws -> Scope {
        if let issue = failures[grant.directory], issue != .readOnly,
           issue != .staleBookmark || grant.bookmark.isEmpty { throw issue }
        let info = try inspect(grant.directory)
        return Scope(grant.directory, info.volume) {}
    }
    func inspect(_ url: URL) throws -> (volume: String, readable: Bool, writable: Bool) {
        let local = root.appendingPathComponent("Volumes", isDirectory: true)
        guard url.resolvingSymlinksInPath().pathComponents.starts(with: local.pathComponents) else {
            throw BackendError.outsideGrant
        }
        return ("isolated", FileManager.default.fileExists(atPath: url.path), failures[url] != .readOnly)
    }
    func copy(_ text: String) throws { copied = text }
    func open(_ urls: [URL], with bundle: String) async throws { throw BackendError.unavailable }
    func reveal(_ urls: [URL]) throws { throw BackendError.unavailable }
    func toggleHidden() throws { throw BackendError.unavailable }
    var ready: Bool { false }
    var count: Int { 0 }
    var urls: [URL] { [] }
    func install(_ handle: @escaping (KeyboardShortcut) -> Bool, failure: @escaping Callback) throws -> Cancel { {} }
    func post(move: Bool) throws { throw BackendError.unavailable }
    func register(_ shortcut: ClickMateKeyboardShortcut, invoke: @escaping Callback) throws -> Cancel { {} }
    #if MICA_ISOLATION
    public var syntheticFrame: CGImage?
    public var screenshotName = "single"
    public var rejectImageCopy = false
    public private(set) var clipboardPNG: Data?
    public func screenshotService() -> any FeatureService { CaptureService(self) }
    #endif

    func frame(_ area: CaptureArea) async throws -> CGImage {
        #if MICA_ISOLATION
        if let syntheticFrame { return syntheticFrame }
        #endif
        guard let context = CGContext(data: nil, width: 240, height: 160, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw BackendError.capture
        }
        for y in 0..<160 {
            context.setFillColor(red: 0.1, green: CGFloat(y)/160, blue: 0.7, alpha: 1)
            context.fill(CGRect(x: 0, y: y, width: 240, height: 1))
        }
        guard let image = context.makeImage() else { throw BackendError.capture }
        return image
    }
    func output(_ image: CGImage, settings: ClickMateScreenshotSettings) throws -> URL? {
        outputCount += 1
        #if MICA_ISOLATION
        if syntheticFrame != nil {
            return try CaptureOutput.write(image, settings: settings, destination: {
                guard ["single", "long", "last"].contains(screenshotName) else { throw BackendError.capture }
                return root.appendingPathComponent(screenshotName + ".png")
            }, copy: { data in
                guard !rejectImageCopy else { return false }
                clipboardPNG = data
                return true
            })
        }
        #endif
        return nil
    }
}
#endif
