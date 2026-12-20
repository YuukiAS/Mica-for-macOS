#if DEBUG || MICA_ISOLATION
import Foundation
import CoreGraphics
import MicaCore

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
