import CoreGraphics
import Foundation
import MicaCore
import XCTest
@testable import MicaBackend

@MainActor
private final class Pixels: CaptureIO {
    var hotkey: Callback?
    var outputs: [Int] = []
    var shift = 0
    var fail = false
    var savedBeforeFailure: URL?
    var outputError: BackendError?

    func register(_ shortcut: ClickMateKeyboardShortcut, invoke: @escaping Callback) throws -> Cancel {
        hotkey = invoke
        return { self.hotkey = nil }
    }

    func frame(_ area: CaptureArea) async throws -> CGImage {
        if fail { throw BackendError.capture }
        // Synthetic scanlines. No screen, pasteboard or desktop access.
        let width = 96, height = 160
        var data: [UInt8] = []
        for y in shift..<(shift + height) {
            for x in 0..<width {
                let value = UInt8(truncatingIfNeeded: y * 113 + x * y * 17 + y * y * 11)
                data += [value, value, value, 255]
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(data) as CFData))
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    func output(_ image: CGImage, settings: ClickMateScreenshotSettings) throws -> URL? {
        outputs.append(image.height)
        if let outputError { throw outputError }
        if let savedBeforeFailure { throw CapturePartialOutput(saved: savedBeforeFailure) }
        return nil
    }
}

@MainActor
final class CaptureTests: XCTestCase {
    func testRetryRequiresTheSameUnconsumedPreview() async throws {
        let io = Pixels(), service = CaptureService(io)
        try await service.start(.defaults) { _ in }
        let area = CaptureArea(display: 1, rect: .init(x: 0, y: 0, width: 96, height: 160))
        guard case let .preview(first) = try await service.run(.preview(area)) else { return XCTFail() }
        io.outputError = .clipboard
        do { _ = try await service.run(.confirm(first)); XCTFail() } catch BackendError.clipboard {}
        XCTAssertEqual(service.status, .preview(first))
        XCTAssertNotNil(service.preview)
        _ = try await service.run(.cancel)
        XCTAssertNil(service.preview)
        guard case let .preview(next) = try await service.run(.preview(area)) else { return XCTFail() }
        do { _ = try await service.run(.confirm(first)); XCTFail() } catch BackendError.staleOperation {}
        XCTAssertEqual(service.status, .preview(next))
        io.outputError = .captureSave
        do { _ = try await service.run(.confirm(next)); XCTFail() } catch BackendError.captureSave {}
        XCTAssertEqual(service.status, .preview(next))
        io.outputError = nil
        _ = try await service.run(.confirm(next))
        XCTAssertEqual(service.status, .saved(nil))
        XCTAssertNil(service.preview)
        var transitions = [CaptureState]()
        service.update = { transitions.append($0) }
        do { _ = try await service.run(.confirm(next)); XCTFail() } catch BackendError.staleOperation {}
        XCTAssertTrue(transitions.isEmpty)
        _ = try await service.run(.cancel)
        transitions.removeAll()
        do { _ = try await service.run(.confirm(next)); XCTFail() } catch BackendError.staleOperation {}
        XCTAssertTrue(transitions.isEmpty)
        XCTAssertEqual(service.status, .idle)
        XCTAssertEqual(io.outputs, [160, 160, 160])
        try await service.stop()
    }

    func testPartialOutputConsumesPreviewTicket() async throws {
        let io = Pixels(), setup = FakeSetup()
        let app = makeBackend(FaultStore(), setup, shots: CaptureService(io))
        setup.grants = [.screenRecording]
        try await app.send(.start)
        try await app.send(.change(.feature(.screenshots, true)))
        try await app.send(.change(.module(.clickMate, true)))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        io.savedBeforeFailure = file
        try await app.capture(.preview(.init(display: 1, rect: .init(x: 0, y: 0, width: 96, height: 160))))
        guard case .preview(let ticket) = app.state.capture else { return XCTFail() }
        try await app.capture(.confirm(ticket))
        XCTAssertEqual(app.state.capture, .partial(file))
        XCTAssertNil(app.previewImage)
        do { try await app.capture(.confirm(ticket)); XCTFail() } catch {}
        XCTAssertEqual(io.outputs, [160])
        try await app.send(.shutdown)
    }

    func testPreviewRequiresConfirmationAndExpiresOnRevocation() async throws {
        let io = Pixels(), setup = FakeSetup()
        let app = makeBackend(FaultStore(), setup, shots: CaptureService(io))
        setup.grants = [.screenRecording]
        try await app.send(.start)
        try await app.send(.change(.feature(.screenshots, true)))
        try await app.send(.change(.module(.clickMate, true)))
        let area = CaptureArea(display: 1, rect: .init(x: 0, y: 0, width: 96, height: 160))
        try await app.capture(.preview(area))
        guard case .preview(let first) = app.state.capture else { return XCTFail() }
        do {
            try await app.send(.change(.shortcut(.screenshots, .finderCutDefault)))
            XCTFail()
        } catch { XCTAssertEqual(error as? BackendError, .staleOperation) }
        XCTAssertEqual(app.state.capture, .preview(first))
        XCTAssertEqual(app.previewImage?.height, 160)
        XCTAssertTrue(io.outputs.isEmpty)
        try await app.capture(.cancel)
        XCTAssertNil(app.previewImage)
        try await app.capture(.begin(area))
        try await app.capture(.previewScroll)
        guard case .preview(let second) = app.state.capture else { return XCTFail() }
        do { try await app.capture(.confirm(first)); XCTFail() } catch {}
        XCTAssertTrue(io.outputs.isEmpty)
        try await app.capture(.confirm(second))
        XCTAssertEqual(io.outputs, [160])
        try await app.capture(.preview(area))
        setup.grants = []
        guard case .preview(let third) = app.state.capture else { return XCTFail() }
        do { try await app.capture(.confirm(third)); XCTFail() } catch {}
        XCTAssertNil(app.previewImage)
        XCTAssertEqual(io.outputs, [160])
    }

    func testIndependentRecordingGateStitchAndCancel() async throws {
        let io = Pixels(), setup = FakeSetup()
        let capture = CaptureService(io)
        let app = makeBackend(FaultStore(), setup, shots: capture)
        try await app.send(.start)
        try await app.send(.change(.feature(.screenshots, true)))
        try await app.send(.change(.module(.clickMate, true)))
        XCTAssertNil(io.hotkey)
        setup.grants = [.screenRecording]
        try await app.send(.recheck)
        let old = try XCTUnwrap(io.hotkey)
        old()
        guard case .selectArea = app.state.capture else { return XCTFail() }
        let area = CaptureArea(display: 1, rect: .init(x: 0, y: 0, width: 96, height: 160))
        try await app.capture(.single(area))
        try await app.capture(.begin(area))
        try await app.capture(.append)
        XCTAssertEqual(app.state.capture, .scrolling(frames: 1, height: 160))
        io.shift = 48
        try await app.capture(.append)
        try await app.capture(.finish)
        XCTAssertEqual(io.outputs, [160, 208])
        try await app.capture(.begin(area))
        try await app.capture(.cancel)
        io.fail = true
        do { try await app.capture(.single(area)); XCTFail() } catch {}
        setup.grants = []
        do { try await app.capture(.single(area)); XCTFail() } catch {}
        old()
        XCTAssertEqual(app.state.capture, .idle)
        XCTAssertNil(io.hotkey)
        XCTAssertEqual(io.outputs.count, 2)
    }
}
