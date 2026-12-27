import AppKit
import Carbon.HIToolbox
import ImageIO
import MicaCore
import ScreenCaptureKit
import UniformTypeIdentifiers

public struct CaptureArea: Sendable, Equatable {
    public let display: UInt32
    public let rect: CGRect
    public init(display: UInt32, rect: CGRect) {
        self.display = display
        self.rect = rect
    }
}

public enum CaptureAction: Sendable {
    case preview(CaptureArea), previewScroll, confirm(UUID)
    case single(CaptureArea), begin(CaptureArea), append, finish, cancel
}

struct CapturePartialOutput: Error { let saved: URL }

public enum CaptureState: Equatable, Sendable {
    case partial(URL), preview(UUID), idle, selectArea(UUID), working, scrolling(frames: Int, height: Int), saved(URL?)

    public var isInProgress: Bool {
        switch self {
        case .idle, .saved, .partial: false
        case .preview, .selectArea, .working, .scrolling: true
        }
    }
}

@MainActor
protocol CaptureIO {
    func register(_ shortcut: ClickMateKeyboardShortcut, invoke: @escaping Callback) throws -> Cancel
    func frame(_ area: CaptureArea) async throws -> CGImage
    func output(_ image: CGImage, settings: ClickMateScreenshotSettings) throws -> URL?
}

@MainActor
final class CaptureService: FeatureService {
    let io: any CaptureIO
    private var cancel: Cancel?
    private var settings: ClickMateScreenshotSettings?
    private var session = UUID()
    private var area: CaptureArea?
    private var stitcher: LongScreenshotStitcher?
    private(set) var preview: CGImage?
    private var busy = false
    var status = CaptureState.idle
    var update: ((CaptureState) -> Void)?

    init(_ io: any CaptureIO) { self.io = io }

    func start(_ preferences: MicaPreferences, report: @escaping @MainActor @Sendable (ServiceEvent) -> Void) async throws {
        let generation = UUID()
        session = generation
        cancel = try io.register(preferences.clickMate.screenshotShortcut) { [weak self] in
            guard let self, self.session == generation, !self.busy, self.area == nil, self.preview == nil else { return }
            self.emit(.selectArea(UUID()))
        }
        settings = preferences.clickMate.screenshotSettings
    }

    private func emit(_ state: CaptureState) {
        status = state
        update?(state)
    }

    func stop() async throws {
        session = UUID()
        cancel?()
        cancel = nil
        settings = nil
        reset()
    }

    private var operation = UUID()
    private func reset() {
        operation = UUID()
        preview = nil
        stitcher = nil
        area = nil
        busy = false
        emit(.idle)
    }

    func run(_ action: CaptureAction) async throws -> CaptureState {
        guard let settings else { throw BackendError.notStarted }
        if case .cancel = action { reset(); return status }
        guard !busy else { throw BackendError.staleOperation }
        // An expired confirmation must not publish .working and briefly
        // replace the controls for the next capture.
        if case let .confirm(id) = action {
            guard status == .preview(id), preview != nil else { throw BackendError.staleOperation }
        } else if preview != nil {
            throw BackendError.staleOperation
        }
        let guardID = operation
        let previous = status
        busy = true
        emit(.working)
        defer {
            if operation == guardID {
                busy = false
                if status == .working { emit(previous) }
            }
        }
        func validate() throws {
            guard operation == guardID, !Task.isCancelled else { throw BackendError.cancelled }
        }
        func output(_ image: CGImage) throws -> CaptureState {
            do { return .saved(try io.output(image, settings: settings)) }
            catch let error as CapturePartialOutput { return .partial(error.saved) }
        }
        switch action {
        case .cancel: break
        case .confirm:
            try validate()
            guard let image = preview else { throw BackendError.staleOperation }
            let result = try output(image)
            preview = nil
            emit(result)
        case .preview(let selection):
            guard area == nil else { throw BackendError.staleOperation }
            let image = try await io.frame(selection)
            try validate()
            preview = image
            emit(.preview(UUID()))
        case .previewScroll:
            guard let stitcher else { throw BackendError.staleOperation }
            let image = try await Task.detached(priority: .utility) { try stitcher.makeImage() }.value
            try validate()
            self.stitcher = nil
            area = nil
            preview = image
            emit(.preview(UUID()))
        case .single(let selection):
            guard area == nil else { throw BackendError.staleOperation }
            let image = try await io.frame(selection)
            try validate()
            emit(try output(image))
        case .begin(let selection):
            guard area == nil else { throw BackendError.staleOperation }
            let image = try await io.frame(selection)
            try validate()
            let new = try await Task.detached(priority: .utility) { try LongScreenshotStitcher(firstFrame: image) }.value
            try validate()
            area = selection
            stitcher = new
            emit(.scrolling(frames: new.frameCount, height: new.pixelHeight))
        case .append:
            guard let area, let stitcher else { throw BackendError.staleOperation }
            let image = try await io.frame(area)
            try validate()
            let result = try await Task.detached(priority: .utility) { try stitcher.append(image) }.value
            try validate()
            guard result != .noOverlap else { throw BackendError.capture }
            emit(.scrolling(frames: stitcher.frameCount, height: stitcher.pixelHeight))
        case .finish:
            guard let stitcher else { throw BackendError.staleOperation }
            let image = try await Task.detached(priority: .utility) { try stitcher.makeImage() }.value
            try validate()
            let result = try output(image)
            self.stitcher = nil
            self.area = nil
            emit(result)
        }
        return status
    }
}

struct MacCapture: CaptureIO {
    func register(_ shortcut: ClickMateKeyboardShortcut, invoke: @escaping Callback) throws -> Cancel {
        let registrar = GlobalHotKeyRegistrar()
        var flags: UInt32 = 0
        if shortcut.modifiers.contains(.command) { flags |= UInt32(cmdKey) }
        if shortcut.modifiers.contains(.option) { flags |= UInt32(optionKey) }
        if shortcut.modifiers.contains(.shift) { flags |= UInt32(shiftKey) }
        if shortcut.modifiers.contains(.control) { flags |= UInt32(controlKey) }
        guard registrar.register(keyCode: UInt32(shortcut.keyCode), modifiers: flags, handler: invoke) else {
            registrar.invalidate()
            throw BackendError.shortcutConflict
        }
        return { registrar.invalidate() }
    }

    func frame(_ area: CaptureArea) async throws -> CGImage {
        guard CGPreflightScreenCaptureAccess() else { throw BackendError.setup(.screenRecording) }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == area.display }),
              !area.rect.isEmpty, CGRect(origin: .zero, size: display.frame.size).contains(area.rect) else {
            throw BackendError.selection
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.sourceRect = area.rect
        config.width = Int(area.rect.width * CGFloat(filter.pointPixelScale))
        config.height = Int(area.rect.height * CGFloat(filter.pointPixelScale))
        config.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    func output(_ image: CGImage, settings: ClickMateScreenshotSettings) throws -> URL? {
        guard CGPreflightScreenCaptureAccess() else { throw BackendError.setup(.screenRecording) }
        return try CaptureOutput.write(image, settings: settings, destination: {
            let desktop = try FileManager.default.url(for: .desktopDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: false)
            return desktop.appendingPathComponent("Mica-\(UUID().uuidString).png")
        }, copy: { data in
            let board = NSPasteboard.general
            board.clearContents()
            return board.setData(data, forType: .png)
        })
    }
}

@MainActor
enum CaptureOutput {
    static func write(_ image: CGImage, settings: ClickMateScreenshotSettings,
                      destination: () throws -> URL, copy: (Data) -> Bool) throws -> URL? {
        let data = NSMutableData()
        guard let encoder = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw BackendError.capture }
        CGImageDestinationAddImage(encoder, image, nil)
        guard CGImageDestinationFinalize(encoder) else { throw BackendError.capture }
        var saved: URL?
        if settings.savesToDesktop {
            do {
                let file = try destination()
                try (data as Data).write(to: file, options: .withoutOverwriting)
                saved = file
            } catch { throw BackendError.captureSave }
        }
        if settings.copiesToClipboard {
            guard copy(data as Data) else {
                if let saved { throw CapturePartialOutput(saved: saved) }
                throw BackendError.clipboard
            }
        }
        return saved
    }
}
