#if DEBUG || MICA_ISOLATION
import Foundation
import CoreGraphics
import MicaCore
import NoBadgeCore

// Debug adapter for the isolated host. The receiver and the host still exchange
// versioned files, and use the production scope resolver and command validation.
@MainActor
public final class Inspection: FolderSystem, FinderEffects, CutIO, CaptureIO {
    private let root: URL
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
    func frame(_ area: CaptureArea) async throws -> CGImage {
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
        return nil
    }
}
#endif
