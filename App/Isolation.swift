#if MICA_ISOLATION
import AppKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import MicaBackend
import MicaCore

// Enabled only in the separately built inspection configuration. No system
// service, window enumeration, live picker, TCC or cross-process event input.
@MainActor
enum Isolation {
    final class Setup: SystemSetup {
        var checked = [MicaSetupRequirement]()
        var granted = Set<MicaSetupRequirement>()
        var guided = [MicaSetupRequirement]()
        var login = LoginStatus.disabled
        func status(_ requirement: MicaSetupRequirement, preferences: MicaPreferences) -> MicaSetupStatus {
            checked.append(requirement)
            return granted.contains(requirement) ? .satisfied : .missing
        }
        func guide(_ requirement: MicaSetupRequirement) throws { guided.append(requirement) }
        func registerLogin(_ enabled: Bool) throws { login = enabled ? .registered : .disabled }
    }
    final class Service: BadgeService {
        var dirty = false
        func start(_ preferences: MicaPreferences,
                   report: @escaping @MainActor @Sendable (ServiceEvent) -> Void) async throws {}
        func stop() async throws {}
        func pending() async throws -> Bool { dirty }
        func restore() async throws { dirty = false }
    }

    static let setup = Setup()
    static let badges = Service()
    static let windows = AutoQuitInspection()
    static let scrolling = WheelInspection()
    static let io = Inspection(root: root)
    static var cancelSelection = false
    static let area = CaptureArea(display: 0, rect: CGRect(x: 0, y: 0, width: 240, height: 160))
    static var urls: [URL] = []
    static var app: (String, String)? = ("com.colliderli.iina", "IINA")
    static func name(_ id: String) -> String {
        if env["MICA_INSPECT"] == "autoQuit", id == "example.player" { return "Player" }
        return id == app?.0 ? (app?.1 ?? id) : id
    }
    static let env = ProcessInfo.processInfo.environment
    static let root: URL = {
        guard let path = env["MICA_TEST_ROOT"], let build = env["MICA_BUILD_ROOT"],
              build.hasPrefix("/"), path.hasPrefix(build + "/private/"), !path.contains(".."),
              FileManager.default.isWritableFile(atPath: path),
              URL(fileURLWithPath: path).resolvingSymlinksInPath().path == path else {
            exit(9)
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }()

    static func preflight() {
        guard let mode = env["MICA_INSPECT"],
              ["cold", "workflow", "matrix", "interactive", "review", "recovery",
               "startupFailure", "navigation", "folders", "badges", "autoQuit", "ctrlWheel", "preferences", "writers", "screenshots", "moves", "archive", "soak"].contains(mode) else { exit(9) }
        _ = root
        print("ISOLATED_START mode=\(mode)")
        // Bound even a modal run-loop stall to this process.
        if mode != "interactive" { alarm(mode == "soak" ? 2_040 : (mode == "matrix" ? 180 : 45)) }
    }

    static func closeFailureWindow(_ delegate: ApplicationDelegate) async {
        try? await settle()
        guard delegate.model == nil, let win = delegate.window, win.isVisible,
              delegate.applicationShouldTerminateAfterLastWindowClosed(NSApp),
              elements(win).contains(where: { $0.label == Words.loadError.text || $0.value == Words.loadError.text }),
              setup.checked.isEmpty, setup.guided.isEmpty else { exit(60) }
        // AppKit must terminate this process. The preflight alarm catches a lingering app.
        win.performClose(nil)
    }

    static func make() throws -> MicaBackend {
        if env["MICA_INSPECT"] == "startupFailure" { throw BackendError.unavailable }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = FileMicaPreferencesStore(fileURL: root.appendingPathComponent("prefs.json"))
        if env["MICA_INSPECT"] == "screenshots" {
            setup.granted = [.screenRecording]
            return MicaBackend(store: store, setup: setup, wheel: Service(), autoQuit: Service(),
                badges: badges, finder: Service(), cut: Service(), screenshots: io.screenshotService())
        }
        if env["MICA_INSPECT"] == "writers" { setup.granted = [.accessibility] }
        if env["MICA_INSPECT"] == "preferences" {
            setup.granted = [.accessibility]
            if CommandLine.arguments.last == "edit" {
                let legacy = #"{"schemaVersion":1,"modules":{"autoQuit":true},"autoQuit":{"allowlist":["com.colliderli.iina"]}}"#
                try Data(legacy.utf8).write(to: store.fileURL, options: .withoutOverwriting)
            }
        }
        var service: any BadgeService = badges
        if env["MICA_INSPECT"] == "badges" {
            let phase = CommandLine.arguments.last
            setup.granted = [.accessibility]
            if phase == "interrupt" || phase == "disable" { setup.granted.insert(.fullDiskAccess) }
            service = try io.badgeService(seed: phase == "interrupt") { setup.granted.contains(.fullDiskAccess) }
        }
        if env["MICA_INSPECT"] == "soak" {
            setup.granted = [.folderAccess, .finderExtension, .accessibility, .screenRecording]
            scrolling.allowed = true
            return try io.backend(store: store, setup: setup, wheel: scrolling.service(),
                                  autoQuit: windows.service(), badges: service)
        }
        let quit = env["MICA_INSPECT"] == "autoQuit" ? windows.service() : Service()
        let wheel = env["MICA_INSPECT"] == "ctrlWheel" ? scrolling.service() : Service()
        return try io.backend(store: store, setup: setup, wheel: wheel, autoQuit: quit, badges: service)
    }

    static func run(_ delegate: ApplicationDelegate, background: Bool) async {
        guard let model = delegate.model else { exit(10) }
        do {
            try await settle()
            if env["MICA_INSPECT"] == "review" {
                try await review(delegate)
                // Let the main queue unwind before AppKit enters its modal termination loop.
                RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
                return
            }
            if env["MICA_INSPECT"] == "recovery" {
                guard let win = delegate.window, win.isVisible else { exit(12) }
                try await recovery(win, model)
            }
            if background {
                guard delegate.window == nil, setup.guided.isEmpty else { exit(11) }
                _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
            }
            guard let win = delegate.window, win.isVisible else { exit(12) }
            win.performClose(nil)
            guard !win.isVisible, model.state.started else { exit(13) }
            _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
            guard delegate.window === win, win.isVisible else { exit(14) }
            try await settle()
            if env["MICA_INSPECT"] == "interactive" { return }
            if env["MICA_INSPECT"] == "soak" {
                try await soak(win, model, delegate, background: background)
            } else if env["MICA_INSPECT"] == "screenshots" {
                try await screenshots(win, model, delegate)
            } else if env["MICA_INSPECT"] == "writers" {
                try await competingWriters(win, model)
            } else if env["MICA_INSPECT"] == "preferences" {
                try await preferencesWorkflow(win, model)
            } else if env["MICA_INSPECT"] == "ctrlWheel" {
                try await wheelWorkflow(win, model)
            } else if env["MICA_INSPECT"] == "autoQuit" {
                try await autoQuitWorkflow(win, model)
            } else if env["MICA_INSPECT"] == "badges" {
                try await badgeRecovery(win, model)
            } else if env["MICA_INSPECT"] == "archive" {
                try await archiveWorkflow(win, model)
            } else if env["MICA_INSPECT"] == "moves" {
                try await moveWorkflow(win, model)
            } else if env["MICA_INSPECT"] == "folders" {
                try await folderWorkflow(win, model)
            } else if env["MICA_INSPECT"] == "navigation" {
                try await navigation(win, model)
            } else if env["MICA_INSPECT"] == "workflow" {
                try await workflow(win, model)
            } else if env["MICA_INSPECT"] == "matrix" {
                try await matrix(win, model)
            } else if env["MICA_INSPECT"] == "cold" {
                let app = model.backend
                if background {
                    guard app.state.preferences.autoQuit.excluded.contains("com.colliderli.iina"),
                          app.state.preferences.modules.autoQuit, app.state.running.isEmpty,
                          Set(setup.checked) == [.accessibility], setup.guided.isEmpty,
                          app.state.missing[.module(.autoQuit)] == [.accessibility] else { exit(15) }
                } else {
                    guard app.state.preferences == .defaults, app.state.running.isEmpty,
                          setup.checked.isEmpty, setup.guided.isEmpty else { exit(19) }
                    try snapshot(win, id: "fresh")
                    try await app.send(.change(.module(.autoQuit, true)))
                    try await app.send(.change(.add("com.colliderli.iina")))
                    try await app.send(.change(.exclude("com.colliderli.iina", true)))
                    guard app.state.preferences.autoQuit.monitored.isEmpty else { exit(16) }
                }
                try await settle()
                try snapshot(win, id: background ? "reopen" : "manual")
            }
            await model.stop()
            io.stop()
            guard model.backend.state.running.isEmpty else { exit(17) }
            if env["MICA_INSPECT"] == "soak" {
                try await settle()
                guard model.backend.inspectionCounts == (0, 0), windows.stopped,
                      model.backend.previewImage == nil, model.state.moves.isEmpty else { exit(72) }
                print("soak shutdown streams=0 unfinished=0 timers=0")
            }
            print("ISOLATED_OK background=\(background)")
            exit(0)
        } catch {
            print("ISOLATED_FAILURE \(type(of: error))")
            exit(18)
        }
    }

    // Enter through the actual failed startup screen and retry a file repaired
    // outside the app. Only the harness replaces its own malformed fixture.
    private static func recovery(_ win: NSWindow, _ model: SettingsModel) async throws {
        guard !model.state.started, model.state.lastError == .corruptPreferences,
              setup.checked.isEmpty, setup.guided.isEmpty, model.state.running.isEmpty else { exit(52) }
        try snapshot(win, id: "unreadable")
        try await click(Words.retry.text, in: win)
        guard !model.state.started, model.state.lastError == .corruptPreferences,
              model.state.retryID != nil, setup.checked.isEmpty, setup.guided.isEmpty else { exit(53) }
        let url = root.appendingPathComponent("prefs.json")
        try FileManager.default.moveItem(at: url, to: root.appendingPathComponent("original-invalid.json"))
        try FileMicaPreferencesStore(fileURL: url).save(.defaults)
        try await click(Words.retry.text, in: win)
        guard model.state.started, model.state.lastError == nil, model.state.retryID == nil,
              model.state.running.isEmpty, model.prefs == .defaults, setup.checked.isEmpty,
              setup.guided.isEmpty, model.page == .home else { exit(54) }
        try snapshot(win, id: "recovered")
    }

    // Each argument is a local window action. Only the application sees these NSEvents.
    // Do not pre-navigate, grant permissions, or change the backend behind the reviewer.
    private static func review(_ delegate: ApplicationDelegate) async throws {
        let steps = CommandLine.arguments.dropFirst().filter { $0 != "--background" }
        for (index, step) in ([""] + steps).enumerated() {
            if step == "reopen" {
                _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: delegate.window?.isVisible == true)
            } else if !step.isEmpty {
                guard let win = delegate.window, win.isVisible else { exit(51) }
                switch step {
                case "close": win.performClose(nil)
                case "esc": try await key(53, character: "\u{1b}", in: win)
                case "tab": try await key(48, character: "\t", in: win)
                case "minimum": win.setFrame(NSRect(x: 60, y: 80, width: 700, height: 520), display: true)
                case "end": try await key(119, character: "\u{f72b}", in: win, flags: .function)
                case "home": try await key(115, character: "\u{f729}", in: win, flags: .function)
                case "pgdn": try await key(121, character: "\u{f72d}", in: win, flags: .function)
                case "pgup": try await key(116, character: "\u{f72c}", in: win, flags: .function)
                case "wheel":
                    guard let scroll = (win as? SettingsWindow)?.pageScrollView else { exit(64) }
                    try await wheel(scroll)
                default: try await click(step, in: win)
                }
            }
            try await settle()
            if let win = delegate.window, win.isVisible {
                try snapshot(win, id: "step-\(index)")
                print("step-\(index)", actions(win).map { $0.0 })
            } else {
                print("step-\(index) no visible window")
            }
        }
    }

    // No system event posting. This is delivered to the isolated scroll view only.
    private static func wheel(_ scroll: NSScrollView) async throws {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                               wheel1: -900, wheel2: 0, wheel3: 0),
              let event = NSEvent(cgEvent: cg) else { exit(61) }
        scroll.scrollWheel(with: event)
        try await settle()
    }

    // Each width runs in its own process so the visible Quit action can be
    // tested through the normal termination path without affecting other apps.
    private static func navigation(_ win: NSWindow, _ model: SettingsModel) async throws {
        guard let width = Int(CommandLine.arguments.last ?? ""), [700, 820, 1024].contains(width),
              model.page == .home, !model.prefs.launchAtLogin else { exit(62) }
        let expected = NSSize(width: width, height: width == 700 ? 520 : 600)
        let requested = width == 700 ? NSSize(width: 400, height: 280) : expected
        win.setFrame(NSRect(x: 60, y: 680 - requested.height, width: requested.width, height: requested.height),
                     display: true)
        try await settle()
        guard win.minSize == NSSize(width: 700, height: 520), win.frame.size == expected else { exit(63) }
        try await click(Words.general.text, in: win)
        guard model.page == .general, let scroll = (win as? SettingsWindow)?.pageScrollView else { exit(64) }

        // Header and offscreen rows also have accessibility frames. Test
        // containment in the clip view, not just presence in the AX tree.
        func visible(_ title: String) -> Bool {
            let viewport = scroll.contentView.convert(scroll.contentView.bounds, to: nil)
            return elements(win).contains {
                $0.enabled && $0.label == title && !$0.frame.isEmpty && viewport.contains($0.frame)
            }
        }
        guard visible(Words.login.text), !visible(Words.quit.text) else { exit(65) }
        try snapshot(win, id: "top")
        try await key(119, character: "\u{f72b}", in: win, flags: .function)
        guard visible(Words.quit.text) else { exit(66) }
        try snapshot(win, id: "end")
        try await key(115, character: "\u{f729}", in: win, flags: .function)
        guard visible(Words.login.text), !visible(Words.quit.text) else { exit(67) }

        // Give the actual login switch local first-responder status without
        // activating a window or modifying macOS keyboard navigation settings.
        guard let toggle = firstToggle(scroll), win.makeFirstResponder(toggle),
              win.firstResponder === toggle else { exit(68) }
        try await key(121, character: "\u{f72d}", in: win, flags: .function)
        guard visible(Words.quit.text), win.firstResponder === toggle else { exit(69) }
        try await key(116, character: "\u{f72c}", in: win, flags: .function)
        guard visible(Words.login.text), !visible(Words.quit.text), win.firstResponder === toggle else { exit(70) }

        let undoLogin = Words.undoSetting.format(Words.login.text)
        try await click(Words.login.text, in: win)
        guard model.prefs.launchAtLogin, setup.login == .registered, !visible(undoLogin) else { exit(71) }
        try await wheel(scroll)
        guard visible(undoLogin), visible(Words.quit.text) else { exit(72) }
        try snapshot(win, id: "wheel")
        try await click(undoLogin, in: win)
        guard !model.prefs.launchAtLogin, setup.login == .disabled, visible(Words.quit.text),
              setup.checked.isEmpty, setup.guided.isEmpty else { exit(73) }
        print("navigation width=\(width) clicks=4 keys=4 scrolls=1 localFocus=preserved")
        try await click(Words.quit.text, in: win)
        try await Task.sleep(for: .seconds(3))
        exit(74)
    }

    private static func firstToggle(_ view: NSView) -> NSSwitch? {
        if let toggle = view as? NSSwitch { return toggle }
        for child in view.subviews {
            if let found = firstToggle(child) { return found }
        }
        return nil
    }

    private static func settle() async throws { try await Task.sleep(for: .milliseconds(180)) }

    // Send only local NSEvents to this isolated NSWindow. No event tap,
    // CGEvent posting, cross-process accessibility or desktop capture.
    // SwiftUI supplies accessibility nodes that implement the AppKit selectors
    // without formally adopting NSAccessibilityProtocol. Walk only this content view.
    private struct Element {
        let role: NSAccessibility.Role?
        let label: String
        let frame: NSRect
        let value: String
        let focused: Bool
        let enabled: Bool
    }

    private static func elements(_ win: NSWindow) -> [Element] {
        var result: [Element] = []
        var visited: [ObjectIdentifier: AnyObject] = [:]
        func visit(_ node: AnyObject, _ depth: Int) {
            guard depth < 40, visited.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { return }
            // Several AppKit protocols declare this selector with different return types.
            let selector = #selector(NSAccessibilityProtocol.accessibilityValue)
            let value = node.responds(to: selector) ? node.perform(selector)?.takeUnretainedValue() : nil
            let label = node.accessibilityLabel?() ?? node.accessibilityTitle?() ?? ""
            result.append(Element(role: node.accessibilityRole?(), label: label,
                frame: win.convertFromScreen(node.accessibilityFrame?() ?? .zero),
                value: (value as? NSNumber)?.stringValue ?? (value as? String ?? ""),
                focused: node.isAccessibilityFocused?() ?? false,
                enabled: node.isAccessibilityEnabled?() ?? false))
            for child in node.accessibilityChildren?() ?? [] { visit(child as AnyObject, depth + 1) }
        }
        if let view = win.contentView { visit(view, 0) }
        return result
    }

    private static func actions(_ win: NSWindow) -> [(String, NSRect)] {
        elements(win).compactMap { element in
            let role = element.role
            guard role == .button || role == .checkBox || role?.rawValue == "AXSwitch" else { return nil }
            return (element.label, element.frame)
        }
    }

    private static var mouseSequence = 0

    private static func click(_ text: String, in win: NSWindow) async throws {
        win.contentView?.layoutSubtreeIfNeeded()
        guard let rect = actions(win).first(where: { $0.0 == text })?.1, !rect.isEmpty,
              let view = win.contentView, view.bounds.contains(rect) else {
            print("Missing visible control", text)
            try snapshot(win, id: "missing-control")
            throw BackendError.unavailable
        }
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            guard let event = NSEvent.mouseEvent(with: type, location: .init(x: rect.midX, y: rect.midY),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: win.windowNumber, context: nil, eventNumber: mouseSequence, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0)
            else { throw BackendError.unavailable }
            return event
        }
        // Send a single ordered pair through this process's event queue. Directly
        // dispatching just the down event can leave NSApp.currentEvent stale.
        mouseSequence += 1
        let press = try mouse(.leftMouseDown)
        let release = try mouse(.leftMouseUp)
        NSApp.postEvent(press, atStart: false)
        NSApp.postEvent(release, atStart: false)
        try await settle()
    }

    private static func key(_ code: UInt16, character: String, in win: NSWindow,
                            flags: NSEvent.ModifierFlags = []) async throws {
        for kind in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber,
                context: nil, characters: character, charactersIgnoringModifiers: character,
                isARepeat: false, keyCode: code) else { throw BackendError.unavailable }
            win.sendEvent(event)
        }
        try await settle()
    }

    // Decode the saved PNG and check the red, green and blue landmarks
    // in order. Never consult the system pasteboard.
    private static func checkShot(_ data: Data?, height: Int) throws {
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              let bitmap = NSBitmapImageRep(data: data), bitmap.pixelsWide == 240,
              bitmap.pixelsHigh == height else { exit(170) }
        for (index, y) in [24, 128, 232].enumerated() where y < height {
            guard let color = bitmap.colorAt(x: 44, y: y)?.usingColorSpace(.deviceRGB) else { exit(171) }
            let components = [color.redComponent, color.greenComponent, color.blueComponent]
            guard components[index] > 0.75, components.enumerated().allSatisfy({
                $0.offset == index || $0.element < 0.35
            }) else { exit(172) }
        }
    }

    private static func screenshots(_ win: NSWindow, _ model: SettingsModel, _ delegate: ApplicationDelegate) async throws {
        win.setFrame(NSRect(x: 60, y: 80, width: 820, height: 600), display: true)
        try await settle()
        let file = root.appendingPathComponent("single.png"), long = root.appendingPathComponent("long.png")
        let last = root.appendingPathComponent("last.png")
        guard let context = CGContext(data: nil, width: 240, height: 256, bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(173) }
        // Three independently recognizable bands and a non-repeating scanline
        // pattern, cropped at 0, 48 and 96 to make 112-row overlaps.
        for row in 0..<256 {
            let shade = CGFloat((row * 113 + row * row * 11) % 256) / 256
            context.setFillColor(gray: shade, alpha: 1)
            context.fill(CGRect(x: 0, y: 255 - row, width: 240, height: 1))
        }
        for (index, color) in [NSColor.red, .green, .blue].enumerated() {
            context.setFillColor(color.cgColor)
            for bar in 0...index {
                context.fill(CGRect(x: 20 + 63 * bar, y: 216 - 104 * index, width: 50, height: 32))
            }
        }
        guard let original = context.makeImage() else { exit(174) }
        func frame(_ offset: Int) throws {
            guard let image = original.cropping(to: CGRect(x: 0, y: offset, width: 240, height: 160)) else { exit(175) }
            io.syntheticFrame = image
        }
        func sees(_ word: Words) -> Bool {
            elements(win).contains { $0.label == word.text || $0.value == word.text }
        }
        func press(_ word: Words) async throws {
            try await click(word.text, in: win)
            if [.single, .scrollShot, .nextFrame].contains(word) { try await settle() }
            guard win.isVisible else { exit(176) }
        }

        try frame(0)
        try await click(Words.enable.format(Words.click.text), in: win)
        try await press(.tools)
        try await press(.screenshots)
        try await press(.shotSettings)
        guard model.page == .screenshots, model.state.activeFeatures == [.screenshots],
              model.prefs.clickMate.screenshotSettings.copiesToClipboard else { exit(177) }
        io.rejectImageCopy = true
        try await press(.single)
        guard case let .preview(ticket) = model.state.capture, io.outputCount == 0 else { exit(178) }
        try await press(.confirmShot)
        guard sees(.clipError), model.state.capture == .preview(ticket), io.clipboardPNG == nil else { exit(179) }
        try snapshot(win, id: "copy-failed")
        io.rejectImageCopy = false
        try await press(.retry)
        try checkShot(io.clipboardPNG, height: 160)
        try snapshot(win, id: "copy-retry")
        guard model.state.capture == .saved(nil), sees(.saved), !sees(.clipError) else { exit(180) }

        try await press(.desktop)
        io.rejectImageCopy = true
        try await press(.single)
        try await press(.confirmShot)
        guard model.state.capture == .partial(file), sees(.partialOutput), !sees(.retry),
              elements(win).contains(where: { $0.value == file.path || $0.label == file.path }),
              model.backend.previewImage == nil else { exit(181) }
        try checkShot(Data(contentsOf: file), height: 160)
        try snapshot(win, id: "partial")
        io.rejectImageCopy = false

        win.setFrame(NSRect(x: 60, y: 80, width: 700, height: 520), display: true)
        try await settle()
        try await press(.scrollShot)
        try frame(48)
        try await press(.nextFrame)
        guard model.state.capture == .scrolling(frames: 2, height: 208) else { exit(182) }
        try await press(.cancel)
        guard model.state.capture == .idle, model.backend.previewImage == nil,
              !FileManager.default.fileExists(atPath: long.path), io.outputCount == 3 else { exit(183) }
        try frame(0)
        try await press(.scrollShot)
        try await press(.nextFrame)
        guard model.state.capture == .scrolling(frames: 1, height: 160) else { exit(184) }
        for offset in [48, 96] {
            try frame(offset)
            try await press(.nextFrame)
        }
        guard model.state.capture == .scrolling(frames: 3, height: 256) else { exit(185) }
        try snapshot(win, id: "three-frames")
        try await press(.preview)
        guard case let .preview(longTicket) = model.state.capture, io.outputCount == 3 else { exit(186) }
        try await press(.confirmShot) // A previous single frame occupies this exact path.
        try snapshot(win, id: "save-failed")
        guard model.state.capture == .preview(longTicket), !sees(.saved), sees(.captureSaveError),
              !sees(.captureError), !sees(.recheck) else { exit(187) }
        try checkShot(Data(contentsOf: file), height: 160)
        try checkShot(io.clipboardPNG, height: 160)
        io.screenshotName = "long"
        try await press(.retry)
        guard model.state.capture == .saved(long), model.backend.previewImage == nil,
              sees(.saved), !sees(.captureError), !sees(.captureSaveError), !sees(.retry) else { exit(188) }
        try checkShot(Data(contentsOf: long), height: 256)
        try checkShot(io.clipboardPNG, height: 256)
        try snapshot(win, id: "long-saved")

        try frame(0)
        try await press(.scrollShot)
        try await press(.preview)
        try await press(.confirmShot)
        guard sees(.captureSaveError), sees(.retry) else { exit(191) }
        try await press(.cancel)
        guard model.state.capture == .idle, model.backend.previewImage == nil,
              !sees(.retry), !sees(.captureSaveError), !sees(.confirmShot),
              !FileManager.default.fileExists(atPath: last.path), io.outputCount == 6 else { exit(189) }
        try snapshot(win, id: "cancelled")
        try await press(.single)
        try await press(.confirmShot)
        guard case let .preview(old) = model.state.capture, sees(.retry) else { exit(192) }
        win.performClose(nil)
        try await settle()
        guard !win.isVisible, model.state.started else { exit(193) }
        _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        try await settle()
        try snapshot(win, id: "reopened")
        guard win.isVisible, model.state.capture == .idle, model.backend.previewImage == nil,
              model.state.activeFeatures == [.screenshots], !sees(.retry), !sees(.captureSaveError),
              io.outputCount == 7 else { exit(194) }
        do { try await model.backend.capture(.confirm(old)); exit(195) }
        catch BackendError.staleOperation {}
        io.screenshotName = "last"
        try await press(.single)
        try await press(.confirmShot)
        guard model.state.capture == .saved(last), io.outputCount == 8,
              Set(setup.checked) == [.screenRecording], setup.guided.isEmpty else { exit(190) }
        try checkShot(Data(contentsOf: last), height: 160)
        try checkShot(io.clipboardPNG, height: 160)
        try snapshot(win, id: "reused")
        print("screenshots copy-retry partial cancel duplicate stitch=240x256 collision retry reopen reuse")
    }

    // Two isolated app instances start from the same v1 file. Only the
    // inspection owner pauses in the gap between comparison and replacement.
    private static func competingWriters(_ win: NSWindow, _ model: SettingsModel) async throws {
        win.setFrame(NSRect(x: 60, y: 80, width: 700, height: 520), display: true)
        let owner = CommandLine.arguments.dropLast().last == "owner"
        let interrupted = CommandLine.arguments.last == "interrupt"
        let store = FileMicaPreferencesStore(fileURL: root.appendingPathComponent("prefs.json"))
        let base = model.prefs, id = "com.colliderli.iina"
        guard base.revision == 0, base.autoQuit.monitored == [id], base.modules.autoQuit else { exit(160) }
        let compared = root.appendingPathComponent("compared")
        let attempted = root.appendingPathComponent("attempted")
        let deadline = ContinuousClock.now + .seconds(15)
        try await settle()
        if owner {
            Inspection.afterPreferenceComparison = {
                try Data().write(to: compared, options: .withoutOverwriting)
                while !FileManager.default.fileExists(atPath: attempted.path) {
                    guard ContinuousClock.now < deadline else { exit(161) }
                    Thread.sleep(forTimeInterval: 0.01)
                }
                if interrupted { _exit(0) } // No cleanup or explicit unlock.
            }
            defer { Inspection.afterPreferenceComparison = nil }
            try await click(Words.enable.format(Words.autoQuit.text), in: win)
            guard !interrupted, !model.prefs.modules.autoQuit, model.prefs.revision == 1,
                  try store.load() == model.prefs else { exit(162) }
            return
        }
        func waitFor(_ marker: URL) async throws {
            while !FileManager.default.fileExists(atPath: marker.path) {
                guard ContinuousClock.now < deadline else { exit(163) }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        try await click(Words.list.text, in: win)
        try await waitFor(compared)
        let start = ContinuousClock.now
        try await click(Words.excludeApp.format(name(id)), in: win)
        let elapsed = start.duration(to: .now)
        let afterAttempt = try store.load()
        try Data().write(to: attempted, options: .withoutOverwriting)
        try await waitFor(root.appendingPathComponent("owner-exited"))
        let published = try store.load()
        guard elapsed < .seconds(2), model.state.lastError == .saveBusy,
              model.state.retryID != nil, model.state.preferenceIssue == nil,
              model.prefs == base, afterAttempt == base, model.state.running == [.module(.autoQuit)],
              elements(win).contains(where: { $0.value == Words.saveBusy.text || $0.label == Words.saveBusy.text })
        else {
            print("Unexpected competing save", elapsed, "attempt", afterAttempt.revision,
                  afterAttempt.autoQuit.excluded, "final", published.revision, published.autoQuit.excluded)
            exit(164)
        }
        try snapshot(win, id: "busy")
        try await click(Words.retry.text, in: win)
        if interrupted {
            guard published == base else { exit(165) }
        } else {
            guard published.revision == 1, !published.modules.autoQuit,
                  model.state.preferenceIssue == .staleOperation, model.state.retryID == nil,
                  model.prefs == base, try store.load() == published else { exit(166) }
            try snapshot(win, id: "conflict")
            try await click(Words.reloadSettings.text, in: win)
            guard model.prefs == published, model.state.running.isEmpty else { exit(167) }
            try await click(Words.excludeApp.format(name(id)), in: win)
        }
        var expected = published
        expected.revision += 1
        expected.autoQuit.excluded.insert(id)
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any]
        guard raw?["schemaVersion"] as? Int == MicaPreferences.currentSchemaVersion,
              model.prefs == expected, try store.load() == expected, model.state.lastError == nil,
              model.state.retryID == nil, setup.guided.isEmpty, setup.login == .disabled else { exit(168) }
        try snapshot(win, id: "saved")
        print("writers", interrupted ? "interrupt" : "commit", "busy", elapsed, "revision", expected.revision)
    }

    private static func preferencesWorkflow(_ win: NSWindow, _ model: SettingsModel) async throws {
        win.setFrame(NSRect(x: 60, y: 80, width: 700, height: 520), display: true)
        try await settle()
        let store = FileMicaPreferencesStore(fileURL: root.appendingPathComponent("prefs.json"))
        let id = "com.colliderli.iina", other = "example.writer"
        let reload = Words.reloadSettings.text
        if CommandLine.arguments.last == "reopen" {
            guard model.prefs == (try store.load()), model.prefs.revision == 4,
                  model.prefs.modules == MicaModuleToggles(autoQuit: true),
                  model.prefs.autoQuit.monitored == [other], model.prefs.autoQuit.excluded == [id],
                  model.prefs.clickMate.features.finderCut, model.prefs.launchAtLogin,
                  model.state.running == [.module(.autoQuit)], model.state.login == .disabled,
                  model.state.preferenceIssue == nil, model.state.undoID == nil,
                  setup.guided.isEmpty else { exit(146) }
            try await click(Words.list.text, in: win)
            guard actions(win).contains(where: { $0.0 == Words.resumeApp.format(name(id)) }),
                  actions(win).contains(where: { $0.0 == Words.excludeApp.format(name(other)) }) else { exit(150) }
            try snapshot(win, id: "reopened")
            print("preferences reopen committed-list excluded no-login")
            return
        }
        guard model.prefs.modules.autoQuit, model.prefs.autoQuit.monitored == [id],
              model.state.running == [.module(.autoQuit)] else { exit(146) }
        try await click(Words.list.text, in: win)
        try await click(Words.excludeApp.format(name(id)), in: win)
        let saved = try store.load()
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any]
        guard saved == model.prefs, saved.autoQuit.excluded == [id], saved.revision == 1,
              json?["schemaVersion"] as? Int == MicaPreferences.currentSchemaVersion else { exit(147) }
        var external = saved
        external.modules.autoQuit = false
        external.launchAtLogin = true
        external.autoQuit.allowlist.insert(other)
        external.revision += 1
        try store.save(external)
        try await click(Words.resumeApp.format(name(id)), in: win)
        guard model.state.lastError == .staleOperation, model.prefs == saved,
              try store.load() == external else { exit(148) }
        model.refresh()
        try await settle()
        guard model.state.canReloadPreferences, model.state.undoID == nil, model.state.retryID == nil,
              model.prefs == saved, model.state.running == [.module(.autoQuit)] else { exit(149) }
        try snapshot(win, id: "conflict")

        // Preserve the initial conflicting version while exercising absent,
        // malformed and newer replacements in this run's private directory.
        let original = root.appendingPathComponent("conflicting.json")
        try FileManager.default.moveItem(at: store.fileURL, to: original)
        try await click(reload, in: win)
        guard model.state.preferenceIssue == .readFailed, model.prefs == saved,
              !FileManager.default.fileExists(atPath: store.fileURL.path) else { exit(151) }
        try Data("{".utf8).write(to: store.fileURL, options: .withoutOverwriting)
        try await click(reload, in: win)
        guard model.state.preferenceIssue == .corruptPreferences, model.prefs == saved,
              model.state.running == [.module(.autoQuit)] else { exit(152) }
        try snapshot(win, id: "unreadable")
        do { _ = try store.load(); exit(153) } catch is DecodingError {}
        try FileManager.default.moveItem(at: store.fileURL, to: root.appendingPathComponent("malformed.json"))
        var latest = external
        latest.schemaVersion = 9
        try store.save(latest)
        try await click(reload, in: win)
        guard model.state.preferenceIssue == .newerSchema(9), model.prefs == saved,
              try store.load() == latest else { exit(154) }
        try snapshot(win, id: "future")
        latest.schemaVersion = MicaPreferences.currentSchemaVersion
        latest.clickMate.features.finderCut = true
        latest.revision += 1
        try store.save(latest)
        try await click(reload, in: win)
        guard model.prefs == latest, try store.load() == latest, model.state.preferenceIssue == nil,
              model.state.login == .disabled, model.state.running.isEmpty,
              model.state.undoID == nil, model.state.retryID == nil,
              !actions(win).contains(where: { $0.0 == reload }) else { exit(155) }
        try snapshot(win, id: "reloaded")
        try await click(Words.enabled.text, in: win)
        latest.modules.autoQuit = true
        latest.revision += 1
        guard model.prefs == latest, try store.load() == latest, setup.guided.isEmpty,
              model.state.running == [.module(.autoQuit)], model.state.login == .disabled,
              try FileMicaPreferencesStore(fileURL: original).load() == external else { exit(156) }
        print("preferences edit v1-v2 conflict missing corrupt future reload edit")
    }

    private static func wheelWorkflow(_ win: NSWindow, _ model: SettingsModel) async throws {
        win.setFrame(NSRect(x: 60, y: 80, width: 700, height: 520), display: true)
        try await settle()
        let port = scrolling, feature = MicaFeatureID.module(.ctrlWheel)
        let toggle = Words.enable.format(Words.wheel.text)
        var packet = CtrlWheelSample(bundleIdentifier: CtrlWheelTarget.edge.rawValue, processIdentifier: 41,
            controlActive: true, vertical: 5.5, horizontal: 0, momentum: false, endOfGesture: false,
            precise: true, time: 1)
        guard !port.send(packet), port.checks == 0 else { exit(121) }
        try await click(toggle, in: win)
        guard model.state.missing[feature] == [.accessibility], port.checks == 0 else { exit(122) }
        setup.granted = [.accessibility]
        try await model.backend.send(.change(.module(.autoQuit, true)))
        try await settle()
        guard model.state.missing[feature] == nil, model.state.failures[feature] == .unavailable,
              model.state.running == [.module(.autoQuit)], port.checks > 0, port.starts == 0,
              !port.send(packet) else { exit(123) }
        try snapshot(win, id: "posting-blocked")
        try await click(Words.zoom.text, in: win)
        guard model.page == .wheel else { exit(125) }
        port.allowed = true
        try await click(Words.recheck.text, in: win)
        guard model.state.running.contains(feature), port.starts == 1 else { exit(124) }
        try snapshot(win, id: "targets")

        packet.controlActive = false
        guard !port.send(packet) else { exit(126) }
        packet.controlActive = true
        packet.horizontal = 1
        guard !port.send(packet) else { exit(127) }
        packet.horizontal = 0
        packet.bundleIdentifier = "example.other"
        guard !port.send(packet) else { exit(128) }
        packet.bundleIdentifier = CtrlWheelTarget.edge.rawValue
        guard !port.send(packet, destination: 42), port.send(packet), port.requests.isEmpty else { exit(129) }
        packet.time = 1.01
        packet.vertical = -0.5
        guard port.send(packet, inverted: true), port.requests.count == 1 else { exit(130) }
        packet.vertical = -8
        packet.time = 1.09
        guard port.send(packet), port.requests.count == 1 else { exit(131) }
        packet.time = 1.2
        packet.momentum = true
        guard port.send(packet), port.requests.count == 1 else { exit(132) }
        packet.momentum = false
        packet.precise = false
        packet.vertical = 1
        guard port.send(packet, inverted: true) else { exit(133) }
        packet.time = 1.4
        guard !port.send(packet, release: true) else { exit(134) }
        packet.time = 1.41
        guard port.send(packet) else { exit(135) }
        packet.bundleIdentifier = CtrlWheelTarget.acrobat.rawValue
        packet.processIdentifier = 43
        packet.precise = true
        packet.vertical = -4
        guard port.send(packet), port.requests.count == 3 else { exit(136) }
        packet.vertical = -0.5
        packet.time = 1.42
        guard port.send(packet), port.requests.map(\.keyIntent.key) == [.equal, .minus, .equal, .minus],
              port.requests.map(\.processIdentifier) == [41, 41, 41, 43],
              port.requests.allSatisfy(\.keyIntent.commandModifierOnly),
              port.events == Array(repeating: [true, false], count: 4).flatMap({ $0 }) else { exit(137) }

        port.interrupt()
        port.interrupt()
        try await settle()
        guard port.starts == 2, model.state.running.contains(feature) else { exit(138) }
        port.allowed = false
        port.interrupt()
        try await settle()
        guard model.state.failures[feature] == .unavailable, model.state.missing[feature] == nil,
              !port.send(packet), port.starts == 2, model.state.running == [.module(.autoQuit)] else { exit(139) }
        port.allowed = true
        port.failStart = true
        model.refresh()
        try await settle()
        guard model.state.failures[feature] == .unavailable, !port.send(packet) else { exit(140) }
        try snapshot(win, id: "unavailable")
        port.failStart = false
        try await click(Words.recheck.text, in: win)
        try await key(53, character: "\u{1b}", in: win)
        guard model.page == .home, port.starts == 3 else { exit(141) }
        try await click(toggle, in: win)
        let checks = port.checks
        port.interrupt(late: true)
        model.refresh()
        try await settle()
        guard !model.prefs.modules.ctrlWheel, !port.send(packet), port.checks == checks else { exit(142) }
        try await click(toggle, in: win)
        port.interrupt(late: true)
        try await settle()
        packet.vertical = 4.5
        packet.time = 2
        guard port.starts == 4, port.send(packet), port.requests.count == 5,
              port.requests.last?.keyIntent.key == .equal, setup.guided.isEmpty else { exit(143) }
        setup.granted.remove(.accessibility)
        model.refresh()
        try await settle()
        guard model.state.missing[feature] == [.accessibility], !port.send(packet),
              model.state.failures[feature] == nil else { exit(144) }
        setup.granted.insert(.accessibility)
        model.refresh()
        try await settle()
        port.interrupt(late: true)
        try await settle()
        guard model.state.running.contains(feature), port.starts == 5, port.events.count == 10,
              setup.guided.isEmpty else { exit(145) }
        print("ctrlWheel width=700 preflight precise discrete inverted release retry stale revoke pairs=5")
    }

    private static func autoQuitWorkflow(_ win: NSWindow, _ model: SettingsModel) async throws {
        win.setFrame(NSRect(x: 60, y: 80, width: 700, height: 520), display: true)
        let player = AutoQuitProcessKey(bundleIdentifier: "example.player", processIdentifier: 41)
        let writer = AutoQuitProcessKey(bundleIdentifier: "example.writer", processIdentifier: 43)
        let next = AutoQuitProcessKey(bundleIdentifier: player.bundleIdentifier, processIdentifier: 45)
        let toggle = Words.enable.format(Words.autoQuit.text)
        setup.granted = [.accessibility]
        windows.window(player, open: true)
        windows.window(writer, open: true)
        try await settle()
        try await click(toggle, in: win)
        try await click(Words.list.text, in: win)
        app = (player.bundleIdentifier, "Player")
        try await click(Words.addApp.text, in: win)
        guard windows.watching == [player] else { exit(112) }

        // Reopen just before the deadline, then close again. Adding Writer
        // halfway through the new delay must not consume or reset it.
        windows.window(player, open: false)
        windows.advance(599)
        windows.window(player, open: true)
        windows.advance(1)
        guard windows.requests.isEmpty else { exit(113) }
        windows.window(player, open: false)
        windows.advance(300)
        app = (writer.bundleIdentifier, "Writer")
        try await click(Words.addApp.text, in: win)
        try snapshot(win, id: "both")
        windows.advance(299)
        guard windows.watching == [player, writer], windows.requests.isEmpty else { exit(114) }
        windows.advance(1)
        guard windows.requests == [player] else { exit(115) }
        windows.window(player, open: false)
        windows.advance(600)
        guard windows.requests == [player] else { exit(116) }

        // Excluding one pending process cancels only its own recheck.
        windows.window(player, open: true)
        windows.window(player, open: false)
        windows.window(writer, open: false)
        try await click(Words.excludeApp.format("Player"), in: win)
        windows.advance(600)
        guard windows.requests == [player, writer], windows.watching == [writer] else { exit(117) }
        try snapshot(win, id: "excluded")
        try await click(Words.resumeApp.format("Player"), in: win)
        windows.window(player, open: true)
        windows.window(player, open: false)
        windows.advance(599)
        windows.exitProcess(player)
        windows.window(next, open: false)
        windows.advance(601)
        guard windows.watching == [next, writer], windows.requests == [player, writer] else { exit(118) }
        windows.window(next, open: true)
        windows.window(next, open: false)
        windows.advance(600)
        guard windows.requests == [player, writer, next] else { exit(119) }

        windows.window(next, open: true)
        windows.window(next, open: false)
        try await key(53, character: "\u{1b}", in: win)
        try await click(toggle, in: win)
        windows.advance(600)
        guard windows.stopped, !model.prefs.modules.autoQuit, setup.guided.isEmpty,
              model.prefs.autoQuit.monitored == [player.bundleIdentifier, writer.bundleIdentifier],
              windows.requests == [player, writer, next] else { exit(120) }
        try snapshot(win, id: "disabled")
        print("autoQuit width=700 delay=600 reopen edit exclude pid refusal disable requests=3")
    }

    // Separate application processes reuse only this run's private files.
    private static func badgeRecovery(_ win: NSWindow, _ model: SettingsModel) async throws {
        win.setFrame(NSRect(x: 60, y: 80, width: 700, height: 520), display: true)
        try await settle()
        guard let phase = CommandLine.arguments.last, model.state.started,
              setup.guided.isEmpty else { exit(100) }
        let key = MicaFeatureID.module(.noBadge)
        let switchName = Words.enable.format(Words.badges.text)
        let peers: Set<MicaFeatureID> = [.module(.ctrlWheel), .module(.autoQuit), .clickMate(.finderCut)]
        switch phase {
        case "interrupt":
            for module in [MicaModuleID.ctrlWheel, .autoQuit, .clickMate] {
                try await model.backend.send(.change(.module(module, true)))
            }
            try await model.backend.send(.change(.feature(.finderCut, true)))
            try await model.backend.send(.change(.badges(.init(
                managedApplications: [.init(bundleIdentifier: "a"), .init(bundleIdentifier: "b")],
                selectedFocuses: [.init(identifier: "work", displayName: "Work")]))))
            try await settle()
            try await click(switchName, in: win)
            guard model.state.running == peers.union([key]), model.state.badgeStatus.hidden == 1,
                  try io.badgeFlags() == [5, 5, 15], await io.badgeRefreshes == 1 else { exit(101) }
            // Bypass the normal shutdown restoration only in this isolated process.
            print("badges interrupt journal left in place")
            exit(0)
        case "disable":
            guard model.state.running == peers.union([key]), model.state.badgeStatus.active == ["work"],
                  try io.badgeFlags() == [5, 5, 15], await io.badgeRefreshes == 2 else { exit(102) }
            setup.granted.remove(.fullDiskAccess)
            try await click(switchName, in: win)
            guard model.state.recoveryPending, !model.prefs.modules.noBadge,
                  model.state.running == peers, try io.badgeFlags() == [5, 5, 15] else { exit(103) }
            try await click(Words.showRestore.text, in: win)
            try snapshot(win, id: "disabled")
            guard model.page == .recovery, model.state.badgeStatus == BadgeStatus(),
                  !elements(win).contains(where: { $0.label == Words.focusOn.text || $0.value == Words.focusOn.text })
            else { exit(104) }
        case "restore":
            guard model.state.recoveryPending, !setup.checked.contains(.fullDiskAccess),
                  try io.badgeFlags() == [5, 5, 15], await io.badgeRefreshes == 0 else { exit(105) }
            try snapshot(win, id: "pending")
            try await click(Words.showRestore.text, in: win)
            try await click(Words.restore.text, in: win)
            guard model.state.lastError == .setup(.fullDiskAccess),
                  let retry = model.state.retryID, model.state.recoveryPending else { exit(106) }
            try snapshot(win, id: "blocked")
            setup.granted.insert(.fullDiskAccess)
            model.refresh()
            try await settle()
            guard model.state.retryID == retry, model.state.recoveryPending else { exit(107) }
            try await click(Words.retry.text, in: win)
            guard !model.state.recoveryPending, model.state.retryID == nil, model.state.lastError == nil,
                  try io.badgeFlags() == [7, 5, 15], await io.badgeRefreshes == 1,
                  !actions(win).contains(where: { $0.0 == Words.restore.text }) else { exit(108) }
            try snapshot(win, id: "restored")
        case "clean":
            guard !model.state.recoveryPending, !setup.checked.contains(.fullDiskAccess),
                  try io.badgeFlags() == [7, 5, 15], await io.badgeRefreshes == 0,
                  !actions(win).contains(where: { $0.0 == Words.showRestore.text }) else { exit(109) }
        default: exit(110)
        }
        guard !model.prefs.modules.noBadge, model.state.running == peers, setup.guided.isEmpty else { exit(111) }
        print("badges \(phase) off peers=3")
    }

    // This mode samples the same native process across idles, not a series
    // of short-lived apps. Only the final silent recovery uses a new process.
    private static func soak(_ win: NSWindow, _ model: SettingsModel, _ delegate: ApplicationDelegate,
                             background: Bool) async throws {
        let app = model.backend
        let work = root.appendingPathComponent("Volumes/Work", isDirectory: true)
        let manager = FileManager.default
        let files = ["A", "B", "C"].map { work.appendingPathComponent($0 + ".txt") }
        let player = AutoQuitProcessKey(bundleIdentifier: "example.player", processIdentifier: 41)
        func verifyFiles() throws {
            for file in files {
                guard try String(contentsOf: file, encoding: .utf8) == file.lastPathComponent else { exit(61) }
            }
            guard !manager.fileExists(atPath: work.appendingPathComponent("New Folder").path) else { exit(62) }
        }
        if background {
            try verifyFiles()
            guard model.archives.isEmpty, model.state.moves.isEmpty, app.state.capture == .idle,
                  app.state.running.count == 4, model.prefs.autoQuit.monitored.contains(player.bundleIdentifier),
                  model.activeTools, setup.guided.isEmpty else { exit(63) }
            print("soak recovered background settings=4 drafts=0 moves=0")
            return
        }
        func waitUntil(_ condition: () -> Bool) async throws {
            let limit = ContinuousClock.now + .seconds(5)
            while !condition() {
                guard ContinuousClock.now < limit else { throw BackendError.timeout }
                try await Task.sleep(for: .milliseconds(20))
            }
            try await settle()
        }
        func checkPressure() throws {
            var value: Int32 = 0
            var size = MemoryLayout.size(ofValue: value)
            guard sysctlbyname("kern.memorystatus_vm_pressure_level", &value, &size, nil, 0) == 0,
                  value == 1 else { throw BackendError.unavailable }
        }
        func memory() throws -> (rss: UInt64, footprint: UInt64) {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
            let capacity = Int(count)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            guard result == KERN_SUCCESS, info.phys_footprint > 0 else { throw BackendError.unavailable }
            return (info.resident_size / 1024, info.phys_footprint / 1024)
        }
        func log(_ line: String) { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }
        func editors(_ view: NSView) -> [NSTextView] {
            if let editor = view as? NSTextView, editor.isEditable { return [editor] }
            return view.subviews.flatMap { editors($0) }
        }

        try await archiveWorkflow(win, model)
        guard let long = model.archives.first, let content = win.contentView else { exit(64) }
        let longText = long.editor
        let copy = work.appendingPathComponent("Small.zip")
        try manager.copyItem(at: long.url, to: copy)
        try io.submitSelection("command:editArchive", in: work, items: [copy])
        try await waitUntil { model.archives.count == 2 }
        guard let short = model.archives.first, short.url == copy else { exit(65) }
        short.entry = "Report/Notes.md"
        try await settle()
        try await click(Words.readEntry.text, in: win)
        guard let editor = editors(content).first(where: { $0.string == "first version" }) else { exit(66) }
        editor.insertText("short", replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        try await settle()
        for file in files { try Data(file.lastPathComponent.utf8).write(to: file, options: .withoutOverwriting) }
        windows.window(player, open: true)
        try await app.send(.change(.module(.autoQuit, true)))
        try await app.send(.change(.add(player.bundleIdentifier)))
        try await app.send(.change(.module(.ctrlWheel, true)))
        try await app.send(.change(.feature(.screenshots, true)))
        try await settle()

        let smoke = CommandLine.arguments.last == "--soak-smoke"
        let start = ContinuousClock.now
        let rounds = smoke ? 2 : 32
        var footprints: [UInt64] = []
        var previousBatch: UUID?
        for round in 0..<rounds {
            let due = start + .seconds(smoke ? 0 : round * 60)
            while ContinuousClock.now < due {
                try checkPressure()
                try await Task.sleep(until: min(due, ContinuousClock.now + .seconds(5)), clock: .continuous)
            }
            try checkPressure()
            log("soak start round=\(round)")
            model.go(.home)
            try await settle()
            try await click(Words.list.text, in: win)
            windows.window(player, open: false)
            windows.advance(599)
            windows.window(player, open: true)
            windows.advance(1)
            guard model.page == .autoQuit, windows.watching == [player], windows.requests.isEmpty else { exit(67) }
            for word in [Words.overview, .scope, .overview, .zoom] { try await click(word.text, in: win) }
            guard model.page == .wheel else { exit(68) }
            if round.isMultiple(of: 5) {
                try await app.send(.change(.module(.ctrlWheel, false)))
                try await app.send(.change(.module(.ctrlWheel, true)))
                scrolling.interrupt(late: true)
            }
            model.go(.screenshots)
            try await settle()
            try await click(Words.single.text, in: win)
            try await waitUntil { app.previewImage != nil }
            guard case .preview(let old) = app.state.capture else { exit(69) }
            win.performClose(nil)
            try await waitUntil { app.state.capture == .idle }
            guard !win.isVisible, model.state.started else { exit(70) }
            _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
            try await settle()
            try await click(Words.single.text, in: win)
            try await waitUntil { app.previewImage != nil }
            guard win.isVisible, delegate.window === win, case .preview(let next) = app.state.capture,
                  next != old else { exit(71) }
            do { try await app.capture(.confirm(old)); exit(73) } catch BackendError.staleOperation {}
            guard app.state.capture == .preview(next) else { exit(74) }
            try await click(Words.cancel.text, in: win)

            // A real batch pauses after its first completed move. Exercise
            // both cancellation and a service stop while switching pages.
            model.go(.click)
            try await settle()
            try io.submitSelection("command:moveToNewFolder", in: work, items: files)
            try await waitUntil {
                if case .progress(_, 1, 3) = app.state.file { return true }
                return false
            }
            guard case .progress(let id, 1, 3) = app.state.file else { exit(75) }
            if let previousBatch { try app.cancelFile(previousBatch) }
            previousBatch = id
            if round.isMultiple(of: 2) {
                try await click(Words.finderTools.text, in: win)
                try await waitUntil { !model.activeTools && !model.saving }
                guard app.state.file == nil, model.page == .click else { exit(76) }
                try await click(Words.finderTools.text, in: win)
                try await waitUntil { model.activeTools && !model.saving }
                guard app.state.file == nil else { exit(77) }
            } else {
                try app.cancelFile(id)
                try await waitUntil { !app.state.moves.isEmpty }
                guard case .finished(id, let result) = app.state.file, result.cancelled else { exit(78) }
            }
            guard let move = app.state.moves.first, move.count == 1,
                  !manager.fileExists(atPath: move.source.path) else { exit(79) }
            _ = try await app.performFile(.undoMove(move.id))
            try verifyFiles()
            model.go(.home)
            try await settle()
            try await click(Words.task.text, in: win)
            try await waitUntil { app.inspectionCounts.unfinished == 0 }
            let visible = editors(content).map(\.string)
            guard model.archives.count == 2, long.edited, short.edited,
                  long.editor == longText, short.editor == "short",
                  visible.contains(longText), visible.contains("short") else { exit(80) }
            let counts = app.inspectionCounts
            guard model.page == .task, model.state.running.count == 4, model.state.failures.isEmpty,
                  model.state.moves.isEmpty, model.problem == nil, model.captureProblem == nil,
                  counts == (0, 1), app.state.capture == .idle, app.previewImage == nil,
                  io.outputCount == 0, io.copied == nil, windows.timerCount == 0, setup.guided.isEmpty else { exit(81) }
            setup.checked.removeAll(keepingCapacity: true)
            let descriptors = try manager.contentsOfDirectory(atPath: "/dev/fd").count
            let sample = try memory()
            let elapsed = start.duration(to: .now).components.seconds
            log("soak sample round=\(round) elapsed=\(elapsed) rssKiB=\(sample.rss) footprintKiB=\(sample.footprint) fd=\(descriptors) streams=\(counts.streams) unfinished=\(counts.unfinished) timers=\(windows.timerCount) moves=\(model.state.moves.count) previews=0 drafts=2")
            footprints.append(sample.footprint)
            let recent = footprints.suffix(6)
            if footprints.count > 6, sample.footprint > footprints[3] + 65536 ||
                (sample.footprint > recent.first! + 16384 && zip(recent, recent.dropFirst()).allSatisfy({ $0 < $1 })) {
                throw BackendError.unavailable
            }
        }
        log("soak completed rounds=\(rounds) elapsed=\(start.duration(to: .now).components.seconds)")
    }

    private static func archiveWorkflow(_ win: NSWindow, _ model: SettingsModel) async throws {
        let phase = CommandLine.arguments.last ?? ""
        let peer = phase == "peer" || phase == "delayed"
        let narrow = phase != "820"
        win.setFrame(NSRect(x: 60, y: 80, width: narrow ? 700 : 820, height: narrow ? 520 : 600), display: true)
        let manager = FileManager.default
        // The peer has separate preferences, command channel and HOME. Only
        // its synthetic Work directory is also selected by the owner.
        let shared = phase == "owner" ? root.appendingPathComponent("Volumes/peer") : root
        let dir = shared.appendingPathComponent("Volumes/Work", isDirectory: true)
        let source = dir.appendingPathComponent("Report", isDirectory: true)
        try manager.createDirectory(at: source, withIntermediateDirectories: true)
        let name = "Report/Notes.md"
        let notes = dir.appendingPathComponent(name)
        if !peer {
            try Data("first version".utf8).write(to: notes, options: .withoutOverwriting)
            try Data("keep me".utf8).write(to: source.appendingPathComponent("Kept.txt"), options: .withoutOverwriting)
            try Data([255, 254, 255]).write(to: source.appendingPathComponent("Raw.bin"), options: .withoutOverwriting)
        }
        setup.granted.formUnion([.folderAccess, .finderExtension])
        urls = [dir]
        try await settle()
        try await click(Words.enable.format(Words.click.text), in: win)
        for word in [Words.tools, .finderTools, .folders, .choose] {
            try await click(word.text, in: win)
        }
        guard model.activeTools, let content = win.contentView else { exit(220) }
        func submit(_ command: String, item: URL) async throws -> FileResult {
            var prior: UUID?
            if case let .finished(id, _) = model.state.file { prior = id }
            try io.submitSelection(command, in: dir, items: [item])
            let deadline = ContinuousClock.now + .seconds(4)
            while ContinuousClock.now < deadline {
                if case let .finished(id, result) = model.state.file, id != prior {
                    try await settle()
                    return result
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw BackendError.timeout
        }
        func control<T: NSView>(_ type: T.Type, in parent: NSView) -> T? {
            if let match = parent as? T { return match }
            for child in parent.subviews {
                if let match = control(type, in: child) { return match }
            }
            return nil
        }
        func choose(_ entry: String) async throws {
            // SwiftUI owns the pop-up. Inject only the choice into its
            // binding and verify the value shown by the real window.
            guard let draft = model.archives.first, draft.entries.contains(entry),
                  draft.original == nil else { exit(221) }
            draft.entry = entry
            try await settle()
            guard elements(win).contains(where: {
                $0.role?.rawValue == "AXPopUpButton" && $0.value == entry
            }) else { try snapshot(win, id: "picker-value"); exit(222) }
        }
        func edit(_ text: String) async throws -> NSTextView {
            guard let editor = control(NSTextView.self, in: content), editor.isEditable else { exit(223) }
            editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            try await settle()
            let range = NSRange(location: text.utf16.count > 200 ? text.utf16.count - 12 : 2, length: 4)
            editor.setSelectedRange(range)
            editor.scrollRangeToVisible(range)
            try await settle()
            return editor
        }
        let file = dir.appendingPathComponent("Report.zip")
        if !peer {
            let archive = try await submit("command:compress", item: source)
            guard archive.outputs.first == file else { exit(224) }
        }
        let contents = try await submit("command:editArchive", item: file)
        guard model.page == .task, let draft = model.archives.first, draft.url == file,
              contents.entries.contains(name) else { exit(225) }
        try await choose(name)
        try await click(Words.readEntry.text, in: win)
        guard draft.editor == "first version" else { exit(226) }
        let prefix = peer ? "peer" : "local"
        let local = narrow ? (1...32).map { "\(prefix) draft line \($0)" }.joined(separator: "\n") : "local draft"
        let editor = try await edit(local)
        let selected = editor.selectedRange(), scroll = editor.visibleRect.minY
        try snapshot(win, id: "editing")
        guard draft.edited, draft.editor == editor.string, !narrow || scroll > 0 else {
            print("archive editor", draft.edited, draft.editor.count, editor.string.count, selected, editor.visibleRect, editor.frame)
            exit(227)
        }

        if env["MICA_INSPECT"] == "soak" { return }
        if !["700", "820"].contains(phase) {
            try await click(Words.replace.text, in: win)
            let deadline = ContinuousClock.now + .seconds(16)
            while model.saving && ContinuousClock.now < deadline { try await settle() }
            if phase == "peer" {
                try Data().write(to: dir.appendingPathComponent("resume"), options: .withoutOverwriting)
            }
            try snapshot(win, id: "save-\(phase)")
            print("writer", phase, "draft", draft.edited, "problem", draft.problem?.rawValue ?? "none")
            guard !model.saving, setup.guided.isEmpty, io.copied == nil else { exit(241) }
            if phase == "owner" {
                guard !draft.edited, draft.original == nil, draft.problem == nil else { exit(242) }
                try Data().write(to: dir.appendingPathComponent("published"), options: .withoutOverwriting)
                return
            }
            let expected: Words
            switch phase {
            case "peer": expected = .archiveBusy
            case "occupied": expected = .fileError
            case "moved": expected = .archiveMissing
            case "early", "delayed", "replaced", "inplace": expected = .archiveChanged
            default: exit(243)
            }
            guard draft.problem == expected,
                  elements(win).contains(where: { $0.label == expected.text || $0.value == expected.text }),
                  draft.editor == local, editor.string == local, draft.edited, draft.original != nil,
                  editor.selectedRange() == selected, abs(editor.visibleRect.minY - scroll) < 1,
                  draft.conflicted == (expected == .archiveChanged) else { exit(244) }
            if phase == "peer" {
                while !manager.fileExists(atPath: dir.appendingPathComponent("published").path) {
                    guard ContinuousClock.now < deadline else { exit(245) }
                    try await settle()
                }
                try await click(Words.replace.text, in: win)
                guard draft.problem == .changedEntry, draft.conflicted, draft.editor == local else { exit(246) }
            }
            if draft.conflicted {
                try await click(Words.reloadEntry.text, in: win)
                try await click(Words.cancel.text, in: win)
                guard draft.edited, draft.editor == local, editor.selectedRange() == selected,
                      abs(editor.visibleRect.minY - scroll) < 1 else { exit(247) }
            }
            return
        }

        // The other writer publishes a complete second ZIP, keeping the
        // first archive at the default backup path.
        try Data("other writer".utf8).write(to: notes, options: .atomic)
        let replacement = try await submit("command:compress", item: source)
        guard let newer = replacement.outputs.first, newer.lastPathComponent == "Report 2.zip",
              draft.editor == local else { exit(228) }
        try manager.moveItem(at: file, to: file.appendingPathExtension("bak"))
        try manager.moveItem(at: newer, to: file)
        try await click(Words.replace.text, in: win)
        try snapshot(win, id: "conflict")
        guard case .failed(_, .changedEntry) = model.state.file, draft.editor == local,
              draft.edited else { exit(229) }
        let errors = elements(win).filter { $0.label == Words.changedEntry.text || $0.value == Words.changedEntry.text }
        func sees(_ text: String) -> Bool {
            elements(win).contains { $0.label == text || $0.value == text }
        }
        func unchanged() -> Bool {
            draft.edited && draft.conflicted && draft.editor == local &&
                control(NSTextView.self, in: content) === editor && editor.string == draft.editor &&
                editor.selectedRange() == selected && abs(editor.visibleRect.minY - scroll) < 1
        }
        guard errors.count == 1, !sees(Words.recheck.text), !sees(Words.replace.text),
              sees(Words.reloadEntry.text), unchanged() else { exit(230) }
        try await click(Words.reloadEntry.text, in: win)
        try snapshot(win, id: "confirm")
        guard sees(Words.confirmReloadEntry.format(name)), unchanged() else { exit(231) }
        try await click(Words.cancel.text, in: win)
        guard unchanged(), sees(Words.changedEntry.text) else { exit(232) }

        // Keep the valid archive aside while a failed read is exercised.
        let held = dir.appendingPathComponent("held.zip")
        try manager.moveItem(at: file, to: held)
        try Data("incomplete".utf8).write(to: file, options: .withoutOverwriting)
        try await click(Words.reloadEntry.text, in: win)
        try await click(Words.reloadEntry.text, in: win)
        try snapshot(win, id: "read-failed")
        guard unchanged(), sees(Words.fileError.text), !sees(Words.finished.text),
              try String(contentsOf: file, encoding: .utf8) == "incomplete" else { exit(233) }
        try manager.moveItem(at: file, to: dir.appendingPathComponent("incomplete.txt"))
        try manager.moveItem(at: held, to: file)
        try await click(Words.reloadEntry.text, in: win)
        try await click(Words.reloadEntry.text, in: win)
        guard draft.editor == "other writer", !draft.conflicted, !draft.edited,
              !sees(Words.fileError.text), sees(Words.replace.text) else { exit(234) }
        try snapshot(win, id: "reloaded")
        let revised = try await edit("confirmed revision")
        io.failures[dir] = .readOnly
        try await click(Words.replace.text, in: win)
        try snapshot(win, id: "read-only")
        guard draft.problem == .readOnly, draft.edited, revised.string == "confirmed revision",
              revised.selectedRange() == NSRange(location: 2, length: 4),
              !sees(Words.finished.text) else { exit(235) }
        io.failures[dir] = nil
        try await click(Words.replace.text, in: win)
        guard draft.original == nil, draft.problem == nil, !draft.edited, sees(Words.finished.text)
              else { exit(236) }
        try await click(Words.readEntry.text, in: win)
        guard draft.editor == "confirmed revision" else { exit(237) }
        try await click(Words.cancel.text, in: win)
        try await choose("Report/Raw.bin")
        try await click(Words.readEntry.text, in: win)
        guard draft.original == nil, sees(Words.invalidText.text), !sees(Words.finished.text) else { exit(238) }
        try snapshot(win, id: "binary")
        try await choose(name)
        try await click(Words.readEntry.text, in: win)
        _ = try await edit("next revision")
        try await click(Words.replace.text, in: win)
        try await click(Words.done.text, in: win)
        guard model.archives.isEmpty else { exit(239) }
        _ = try await submit("command:editArchive", item: file)
        try await choose(name)
        try await click(Words.readEntry.text, in: win)
        guard let reopened = model.archives.first, reopened.id != draft.id,
              reopened.editor == "next revision", reopened.problem == nil,
              io.copied == nil, setup.guided.isEmpty else { exit(240) }
        try snapshot(win, id: "reopened")
        print("archive conflict cancel read-failed reload read-only save binary scroll", scroll, "reopen")
    }

    private static func moveWorkflow(_ win: NSWindow, _ model: SettingsModel) async throws {
        win.setFrame(NSRect(x: 60, y: 80, width: 700, height: 520), display: true)
        let manager = FileManager.default
        let dir = root.appendingPathComponent("Volumes/Desk", isDirectory: true)
        let original = dir.appendingPathComponent("New Folder", isDirectory: true)
        try manager.createDirectory(at: original, withIntermediateDirectories: true)
        let keep = original.appendingPathComponent("keep.txt")
        let a = dir.appendingPathComponent("A.txt"), b = dir.appendingPathComponent("B.txt")
        let c = dir.appendingPathComponent("C.txt")
        func write(_ value: String, to file: URL) throws {
            try Data(value.utf8).write(to: file, options: .withoutOverwriting)
        }
        func read(_ file: URL) throws -> String { try String(contentsOf: file, encoding: .utf8) }
        func exists(_ file: URL) -> Bool { manager.fileExists(atPath: file.path) }
        try write("preserve", to: keep)
        try write("alpha", to: a)
        try write("beta", to: b)
        try write("gamma", to: c)
        setup.granted = [.folderAccess, .finderExtension]
        urls = [dir]
        try await settle()
        try await click(Words.enable.format(Words.click.text), in: win)
        for word in [Words.tools, .finderTools, .folders, .choose] {
            try await click(word.text, in: win)
        }
        guard model.page == .folders, model.folders.count == 1, model.activeTools else { exit(200) }

        func move(_ files: [URL]) async throws -> PendingMove {
            let count = model.state.moves.count
            try io.submitSelection("command:moveToNewFolder", in: dir, items: files)
            let deadline = ContinuousClock.now + .seconds(3)
            while model.state.moves.count == count {
                guard ContinuousClock.now < deadline else { exit(201) }
                try await Task.sleep(for: .milliseconds(10))
            }
            try await settle()
            guard model.page == .task, let move = model.state.moves.first, move.count == files.count,
                  case let .finished(_, result) = model.state.file, result.undoID == move.id,
                  result.failures.isEmpty, result.outputs.count == files.count else { exit(202) }
            return move
        }
        let first = try await move([a, b, c])
        let folder = first.destination.deletingLastPathComponent()
        let movedB = folder.appendingPathComponent("B.txt"), movedC = folder.appendingPathComponent("C.txt")
        guard first.source == a, folder.lastPathComponent == "New Folder 2",
              !exists(a), !exists(b), !exists(c), try read(first.destination) == "alpha",
              try read(movedB) == "beta", try read(movedC) == "gamma",
              try read(keep) == "preserve" else { exit(203) }

        // A can return, B's original path is occupied, C was replaced at the destination.
        try write("other beta", to: b)
        let displaced = dir.appendingPathComponent("held.txt")
        try manager.moveItem(at: movedC, to: displaced)
        try write("changed gamma", to: movedC)
        func undoLabel(_ move: PendingMove) -> String {
            let source = model.displayPath(move.source), destination = model.displayPath(move.destination)
            let prefix = move.count > 1 ? Words.firstMoveItem.text : ""
            return prefix + (move.isRetry ? Words.retryNamedMove.format(destination, source, move.count)
                                          : Words.undoNamedMove.format(source, destination, move.count))
        }
        func sees(_ text: String) -> Bool {
            elements(win).contains { $0.label == text || $0.value == text }
        }
        try snapshot(win, id: "initial")
        try await click(undoLabel(first), in: win)
        guard let partial = model.state.moves.first, partial.id != first.id, partial.count == 2,
              case let .finished(_, undo) = model.state.file, undo.outputs == [a],
              undo.failures == [movedB, movedC], try read(a) == "alpha", try read(b) == "other beta",
              !exists(c), try read(movedB) == "beta", try read(movedC) == "changed gamma" else { exit(204) }
        guard partial.isRetry, partial.items.map(\.issue) == [.occupied, .changed],
              sees(Words.moveOccupied.text), sees(Words.moveChanged.text), sees(model.displayPath(movedC)),
              sees(model.displayPath(c)), !sees(undoLabel(first)) else { exit(207) }
        try snapshot(win, id: "partial")
        let second = try await move([b])
        guard second.source == partial.source, second.destination != movedB,
              try read(second.destination) == "other beta", !exists(b) else { exit(205) }
        try snapshot(win, id: "same-source")
        let labels = actions(win).map(\.0).filter { $0.contains(model.displayPath(b)) }
        guard labels.count == 2, Set(labels) == [undoLabel(second), undoLabel(partial)],
              !sees(Words.finished.text), sees(Words.pendingMoveCount.format(2)) else { exit(206) }

        // Retry the older batch, not the newest batch with the same original path.
        try await click(undoLabel(partial), in: win)
        guard let pendingC = model.state.moves.first, pendingC.source == c, pendingC.count == 1,
              model.state.moves.map(\.id) == [pendingC.id, second.id],
              case let .finished(_, firstRetry) = model.state.file,
              firstRetry.outputs == [b], firstRetry.failures == [movedC],
              try read(b) == "beta", try read(second.destination) == "other beta",
              try read(movedC) == "changed gamma" else { exit(208) }
        try snapshot(win, id: "targeted")
        try await click(undoLabel(second), in: win)
        guard let pendingB = model.state.moves.first, pendingB.items.first?.issue == .occupied,
              try read(b) == "beta", try read(second.destination) == "other beta" else { exit(209) }
        let keptB = dir.appendingPathComponent("kept-beta.txt")
        try manager.moveItem(at: b, to: keptB)
        io.failures[dir] = .readOnly
        try await click(undoLabel(pendingB), in: win)
        guard let denied = model.state.moves.first, denied.items.first?.issue == .unavailable,
              sees(Words.moveUnavailable.text), !exists(b), try read(second.destination) == "other beta"
              else { exit(210) }
        try snapshot(win, id: "read-only")
        io.failures[dir] = nil
        try await click(undoLabel(denied), in: win)
        guard model.state.moves.map(\.id) == [pendingC.id], try read(b) == "other beta",
              !exists(second.destination), !sees(Words.finished.text) else { exit(211) }

        let keptC = dir.appendingPathComponent("kept-gamma.txt")
        try manager.moveItem(at: movedC, to: keptC)
        try manager.moveItem(at: displaced, to: movedC)
        let added = folder.appendingPathComponent("added.txt")
        try write("untouched", to: added)
        try await click(undoLabel(pendingC), in: win)
        guard model.state.moves.isEmpty, case let .finished(_, restored) = model.state.file,
              restored.outputs == [c], restored.failures.isEmpty, restored.undoID == nil,
              !sees(undoLabel(pendingC)), sees(Words.finished.text),
              try read(a) == "alpha", try read(b) == "other beta", try read(c) == "gamma",
              try read(keptB) == "beta", try read(keptC) == "changed gamma",
              try read(keep) == "preserve", try read(added) == "untouched",
              io.copied == nil, setup.guided.isEmpty else { exit(212) }
        try snapshot(win, id: "restored")
        print("moves same source partial occupied replaced targeted read-only retry restored")
    }

    private static func folderWorkflow(_ win: NSWindow, _ model: SettingsModel) async throws {
        win.setFrame(NSRect(x: 60, y: 80, width: 700, height: 520), display: true)
        setup.granted = [.folderAccess, .finderExtension]
        let paths = ["Alpha/Work/Assets", "Beta/Work/Assets"]
        urls = try paths.map { name in
            let url = root.appendingPathComponent("Volumes/" + name, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        try await settle()
        try await click(Words.enable.format(Words.click.text), in: win)
        try await click(Words.tools.text, in: win)
        try await click(Words.finderTools.text, in: win)
        try await click(Words.folders.text, in: win)
        try await click(Words.choose.text, in: win)
        guard model.page == .folders, model.folders.count == 2 else { exit(82) }
        let alpha = model.folders[0], beta = model.folders[1]
        let a = model.displayPath(alpha.directory), b = model.displayPath(beta.directory)
        let selectA = Words.chooseItem.format(a), selectB = Words.chooseItem.format(b)
        let undoA = Words.undoNamedFolder.format(a), undoB = Words.undoNamedFolder.format(b)
        let redoA = Words.redoNamedFolder.format(a), redoB = Words.redoNamedFolder.format(b)
        let rows = elements(win).filter { $0.label == selectA || $0.label == selectB }
        guard model.folders.map({ model.folderTitle($0) }) == paths,
              Set(rows.map(\.label)) == [selectA, selectB], rows.count == 2,
              rows.allSatisfy({ $0.value == Words.readWrite.text }) else { exit(83) }
        try await click(selectB, in: win)
        guard model.current == beta else { exit(84) }
        try snapshot(win, id: "twins")
        try await click(Words.copyPath.text, in: win)
        guard io.copied == beta.directory.path, model.copied == beta.id else { exit(85) }
        try await click(Words.removeNamedFolder.format(b), in: win)
        guard let ticket = model.state.undoID, model.folders == [alpha], model.copied == nil,
              model.folderTitle(alpha) == paths[0], model.removedFolder?.title == paths[1],
              actions(win).contains(where: { $0.0 == undoB }) else { exit(86) }
        try snapshot(win, id: "removed")

        // Cancel in the isolated picker. Leave the original ticket untouched.
        try await click(Words.choose.text, in: win)
        urls = []
        try await click(Words.choose.text, in: win)
        guard model.page == .choose, model.state.undoID == ticket, model.folders == [alpha] else { exit(87) }
        try await key(53, character: "\u{1b}", in: win)
        try await click(undoB, in: win)
        guard model.current == beta, model.folders == [alpha, beta] else { exit(88) }
        try await click(selectA, in: win)
        guard model.current == alpha else { exit(89) }
        try await click(redoB, in: win)
        guard model.folders == [alpha], model.current == alpha else { exit(90) }

        // Removing the last item keeps its action both outside and inside
        // the directory list. A later addition invalidates that redo.
        try await click(Words.removeNamedFolder.format(a), in: win)
        guard model.folders.isEmpty, model.current == nil,
              actions(win).contains(where: { $0.0 == undoA }) else { exit(91) }
        try await key(53, character: "\u{1b}", in: win)
        guard model.page == .click, let scroll = (win as? SettingsWindow)?.pageScrollView else { exit(92) }
        try await wheel(scroll)
        try snapshot(win, id: "cross-page")
        try await click(undoA, in: win)
        guard model.page == .click, model.current == alpha else { exit(96) }
        try await click(redoA, in: win)
        guard model.page == .click, model.folders.isEmpty,
              model.removedFolder?.title == paths[0] else { exit(97) }
        try await click(Words.folders.text, in: win)
        guard model.page == .folders, model.folders.isEmpty else { exit(93) }
        try snapshot(win, id: "empty-reentry")
        try await click(undoA, in: win)
        guard let redo = model.state.undoID, model.folders == [alpha], model.current == alpha,
              actions(win).contains(where: { $0.0 == redoA }) else { exit(94) }
        try snapshot(win, id: "restored")
        try await click(Words.choose.text, in: win)
        urls = [beta.directory]
        try await click(Words.choose.text, in: win)
        guard model.folders.map(\.directory) == [alpha.directory, beta.directory],
              model.state.undoID != redo, model.removedFolder == nil,
              !actions(win).contains(where: { $0.0 == redoA || $0.0 == redoB }),
              model.folders.allSatisfy({ FileManager.default.fileExists(atPath: $0.directory.path) }),
              setup.guided.isEmpty else { exit(95) }
        let saved = model.folders
        do {
            _ = try await model.backend.send(.undo(redo))
            exit(98)
        } catch BackendError.staleOperation {}
        guard model.backend.state.preferences.clickMate.finder.folders == saved else { exit(99) }
        print("folders width=700 twins copy cancel undo retarget redo empty cross-page reentry restore supersede stale")
    }

    static func workflow(_ win: NSWindow, _ model: SettingsModel) async throws {
        let id = "com.colliderli.iina"
        for width in [700, 820, 1024] {
            win.setFrame(NSRect(x: 60, y: 80, width: width, height: 600), display: true)
            try await settle()
            try snapshot(win, id: "start-\(width)")
            try await key(48, character: "\t", in: win)
            try snapshot(win, id: "tab-\(width)")
            try await click(Words.list.text, in: win)
            guard model.page == .autoQuit else { exit(41) }
            try await click(Words.enabled.text, in: win)
            guard model.prefs.modules.autoQuit, !model.state.running.contains(.module(.autoQuit)) else { exit(42) }
            let setupLabel = Words.setupAction.format(Words.autoQuit.text, Words.ax.text)
            guard setup.guided.isEmpty else { exit(43) }
            try await click(setupLabel, in: win)
            guard setup.guided == [.accessibility], !model.state.running.contains(.module(.autoQuit))
            else { exit(43) }
            setup.guided.removeAll()
            setup.granted.insert(.accessibility)
            model.refresh()
            try await settle()
            try await click(Words.addApp.text, in: win)
            guard model.prefs.autoQuit.monitored.contains(id) else { exit(44) }
            try await click(Words.excludeApp.format(name(id)), in: win)
            guard model.prefs.autoQuit.excluded.contains(id) else { exit(45) }
            try snapshot(win, id: "excluded-\(width)")
            try await click(Words.resumeApp.format(name(id)), in: win)
            guard model.prefs.autoQuit.monitored.contains(id) else { exit(46) }
            try await click(Words.removeItem.format(name(id)), in: win)
            guard model.prefs.autoQuit.allowlist.isEmpty else { exit(47) }
            try await key(53, character: "\u{1b}", in: win)
            guard model.page == .home else { exit(48) }
            setup.granted.remove(.accessibility)
            try await model.backend.send(.change(.module(.autoQuit, false)))
            try await settle()
            print("workflow width=\(width) clicks=7 keys=2 scrolls=0")
        }
        // Undo follows the saved edit across pages. A cancelled picker keeps
        // that ticket; a newly committed edit replaces the pending redo.
        win.setFrame(NSRect(x: 60, y: 80, width: 700, height: 520), display: true)
        try await settle()
        try await click(Words.enable.format(Words.autoQuit.text), in: win)
        try await click(Words.scope.text, in: win)
        guard model.page == .badges, model.prefs.modules.autoQuit,
              let original = model.state.settingUndo, original.target == .module(.autoQuit),
              let scroll = (win as? SettingsWindow)?.pageScrollView else { exit(75) }
        let choice = app
        app = nil
        try await click(Words.addApp.text, in: win)
        app = choice
        guard model.state.settingUndo == original, model.prefs.noBadge.managedApplications.isEmpty else { exit(76) }
        try await wheel(scroll)
        let undoAuto = Words.undoSetting.format(Words.autoQuit.text)
        try await click(undoAuto, in: win)
        guard !model.prefs.modules.autoQuit else { exit(77) }
        try await click(Words.redoSetting.format(Words.autoQuit.text), in: win)
        guard model.prefs.modules.autoQuit else { exit(78) }
        try await click(undoAuto, in: win)
        try await click(Words.addApp.text, in: win)
        guard !model.prefs.modules.autoQuit,
              model.prefs.noBadge.managedApplications.map(\.bundleIdentifier) == [id] else { exit(79) }
        try await wheel(scroll)
        let managed = Words.badges.text + " " + Words.managed.text
        try snapshot(win, id: "undo-managed")
        try await click(Words.undoSetting.format(managed), in: win)
        guard model.prefs.noBadge.managedApplications.isEmpty, !model.prefs.modules.autoQuit,
              actions(win).contains(where: { $0.0 == Words.redoSetting.format(managed) }) else { exit(80) }
        try await key(53, character: "\u{1b}", in: win)
        guard model.page == .home else { exit(81) }
        print("workflow cross-module width=700 clicks=8 keys=1 scrolls=2")

        // Exercise a row that moves into the attention group after a switch.
        // Each press is sent once, with a postcondition before the next press.
        win.setFrame(NSRect(x: 60, y: 80, width: 820, height: 600), display: true)
        try await settle()
        for (button, page) in [(Words.list, Page.autoQuit), (.overview, .home),
                               (.scope, .badges), (.overview, .home)] {
            try await click(button.text, in: win)
            guard model.page == page else { exit(55) }
        }
        try await click(Words.enable.format(Words.click.text), in: win)
        guard model.state.clickMate == .empty else { exit(56) }
        try await click(Words.tools.text, in: win)
        guard model.page == .click else { exit(57) }
        try await click(Words.screenshots.text, in: win)
        guard model.prefs.clickMate.features.screenshots,
              model.state.missing[.clickMate(.screenshots)] == [.screenRecording],
              model.state.activeFeatures.isEmpty else { exit(58) }
        try await click(Words.undoSetting.format(Words.screenshots.text), in: win)
        guard model.state.clickMate == .empty, setup.guided.isEmpty else { exit(59) }
        try snapshot(win, id: "undo-screenshots")

        setup.granted.insert(.screenRecording)
        try await model.backend.send(.change(.feature(.screenshots, true)))
        try await settle()
        model.go(.menu)
        try await settle()
        cancelSelection = true
        model.startSelection(false)
        try await settle()
        guard model.page == .menu, win.isVisible, model.state.capture == .idle, io.outputCount == 0 else {
            print("cancel failed", model.page, win.isVisible, model.state.capture, io.outputCount)
            try snapshot(win, id: "cancel-failed")
            exit(49)
        }
        cancelSelection = false
    }

    static func matrix(_ win: NSWindow, _ model: SettingsModel) async throws {
        let scenes: [(String, Page)] = [
            ("001",.home), ("002",.badges), ("003",.general), ("004",.shortcuts), ("005",.wheel),
            ("006",.autoQuit), ("007",.autoQuit), ("008",.badges), ("009",.recovery), ("010",.click),
            ("011",.choose), ("012",.folders), ("013",.folders), ("014",.folders), ("015",.folders),
            ("016",.screenshots), ("017",.screenshots), ("018",.general), ("001A",.home),
            ("015R",.folders), ("015A",.folders), ("014A",.folders)
        ]
        let only = env["MICA_SCENE"]
        let app = model.backend
        let grants = try ["下载","文稿","工作/Annual Review/2026/十二月交付/编辑校对与多语言样张/审阅材料","设计归档","Field SSD"].map {
            let directory = root.appendingPathComponent("Volumes/" + $0, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return FolderGrant(id: UUID(), directory: directory,
                        volume: "isolated", bookmark: Data())
        }
        for (code, page) in scenes where only == nil || only == code {
            setup.granted = Set(MicaSetupRequirement.allCases)
            if ["001","002","001A"].contains(code) { setup.granted.remove(.fullDiskAccess) }
            if code == "016" || code == "017" { setup.granted.remove(.screenRecording) }

            badges.dirty = code == "009"
            for key in MicaModuleID.allCases {
                let enabled: Bool
                switch key {
                case .ctrlWheel: enabled = ["001","001A","005","018"].contains(code)
                case .autoQuit: enabled = ["006","007","018"].contains(code)
                case .noBadge: enabled = ["001","001A","002","008"].contains(code)
                case .clickMate: enabled = !["002","005","006","007","008","009"].contains(code)
                }
                try await app.send(.change(.module(key,enabled)))
            }
            for feature in ClickMateFeatureID.allCases {
                let enabled: Bool
                switch feature {
                case .finderTools: enabled = !["004","010","016","017","018"].contains(code)
                case .finderCut: enabled = ["004","010","018"].contains(code)
                case .screenshots: enabled = ["004","016","017"].contains(code)
                }
                try await app.send(.change(.feature(feature,enabled)))
            }
            try await app.send(.change(.shortcut(.screenshots,code == "004" ? .finderCutDefault : .screenshotDefault)))
            try await app.send(.change(code == "007" ? .add("com.colliderli.iina") : .remove("com.colliderli.iina")))
            try await app.send(.change(.badges(.init(
                managedApplications: [.init(bundleIdentifier: "com.tencent.xinWeChat",displayName: "微信")],
                selectedFocuses: [.init(identifier: "doNotDisturb",displayName: Words.doNotDisturb.text)]))))
            io.failures = [grants[2].directory: .readOnly, grants[3].directory: .staleBookmark,
                           grants[4].directory: .offline]
            var finder = FinderSettings()
            finder.folders = code == "011" ? [] : grants
            try await app.send(.change(.finder(finder, revision: app.state.preferences.revision)))
            try await app.send(.recheck)
            try await settle()
            model.path = []
            model.go(page)
            model.selected = grants[code.hasPrefix("015") ? 3 : (code.hasPrefix("014") ? 4 : (code == "013" ? 2 : 1))].id
            switch code {
            case "001A", "017":
                let requirement: MicaSetupRequirement = code == "017" ? .screenRecording : .fullDiskAccess
                let count = setup.guided.count
                model.guide(requirement)
                try await settle()
                guard setup.guided.count == count + 1, setup.guided.last == requirement else { exit(30) }
                setup.granted.insert(requirement)
                model.refresh()
            case "018":
                guard app.state.running.contains(.module(.ctrlWheel)) else { exit(31) }
                setup.granted.remove(.accessibility)
                model.refresh()
                try await settle()
                try await click(Words.checkAccess.text, in: win)
            case "015R", "015A":
                let original = app.state.preferences
                urls = []
                model.chooseFolders(replacing: grants[3].id)
                guard model.selected == grants[3].id, app.state.preferences == original else { exit(32) }
                if code == "015A" {
                    urls = [grants[3].directory]
                    model.chooseFolders(replacing: grants[3].id)
                }
            case "014A":
                guard model.diagnostics[grants[4].id]?.problem == .offline else { exit(33) }
                io.failures.removeValue(forKey: grants[4].directory)
                model.refresh()
            default: break
            }
            try await settle()
            model.diagnose()
            if ["014A", "015A"].contains(code) {
                guard let id = model.selected, let access = model.diagnostics[id],
                      access.monitored && access.writable else { exit(34) }
            }
            if code == "013" {
                guard model.diagnostics[grants[2].id]?.problem == .readOnly else { exit(35) }
                model.copy(grants[2])
                try await settle()
                guard io.copied == grants[2].directory.path else { exit(36) }
                model.copied = nil
            }
            if code == "017" {
                guard model.page == .permissions, model.recordingConfirmed else { exit(40) }
                try await app.capture(.preview(area))
                guard app.previewImage != nil else { exit(37) }
                try await app.capture(.cancel)
                guard io.outputCount == 0 && app.previewImage == nil else { exit(38) }
            }
            if code == "018" {
                let impacted: [MicaFeatureID] = [.module(.ctrlWheel), .module(.autoQuit), .clickMate(.finderCut)]
                guard model.page == .permissions, model.previousGrants.contains(.accessibility),
                      app.state.preferences.modules.ctrlWheel, app.state.preferences.modules.autoQuit,
                      app.state.preferences.clickMate.features.finderCut,
                      impacted.allSatisfy({ app.state.missing[$0]?.contains(.accessibility) == true &&
                                           !app.state.running.contains($0) }) else { exit(39) }
            }
            for width in [820,700,1024] {
                for dark in [false,true] {
                    win.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    win.setFrame(NSRect(x: 60, y: 80, width: width, height: 600), display: true)
                    try await settle()
                    let id = "MM-\(code)-\(width)-" + (dark ? "dark" : "light")
                    try autoreleasepool { try snapshot(win, id: id) }
                    print(id)
                }
            }
        }
    }

    static func snapshot(_ win: NSWindow, id: String) throws {
        guard let view = win.contentView else { exit(20) }
        view.layoutSubtreeIfNeeded()
        win.displayIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(21) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(22) }
        try png.write(to: root.appendingPathComponent(id + ".png"))
        let nodes = elements(win).map { node in
            ["focus": String(node.focused), "enabled": String(node.enabled),
             "role": node.role?.rawValue ?? "", "label": node.label, "value": node.value,
             "frame": NSStringFromRect(node.frame)]
        }
        let record: [String: Any] = ["id":id, "points":NSStringFromRect(view.bounds),
            "scale":win.backingScaleFactor,"pixels":[bitmap.pixelsWide,bitmap.pixelsHigh],"tree":nodes]
        try JSONSerialization.data(withJSONObject: record,options:[.sortedKeys,.prettyPrinted])
            .write(to: root.appendingPathComponent(id + ".json"))
    }
}
#endif
