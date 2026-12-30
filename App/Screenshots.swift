import AppKit
import SwiftUI
import MicaBackend
import MicaCore

struct Screenshots: View {
    @ObservedObject var model: SettingsModel
    var body: some View {
        PageTitle(.screenshots)
        Panel {
            Row(Words.enableShot.text, Words.screenHint.text) {
                Toggle(Words.enableShot.text, isOn: Binding(
                    get: { model.prefs.clickMate.features.screenshots },
                    set: { model.change(.feature(.screenshots, $0)) }))
                    .toggleStyle(.switch).labelsHidden().disabled(!model.prefs.modules.clickMate)
            }
            if !model.prefs.modules.clickMate { Action(.tools) { model.go(.click) } }
            FeatureGuidance(model: model, feature: .clickMate(.screenshots))
            Divider()
            ShortcutRow(model: model, feature: .screenshots)
            Divider()
            Row(Words.output.text, Words.outputHint.text) {
                Toggle(Words.clipboard.text, isOn: output(\.copiesToClipboard))
                    .disabled(!model.prefs.clickMate.screenshotSettings.savesToDesktop)
                Toggle(Words.desktop.text, isOn: output(\.savesToDesktop))
                    .disabled(!model.prefs.clickMate.screenshotSettings.copiesToClipboard)
            }.disabled(model.state.capture.isInProgress)
        }
        if model.state.activeFeatures.contains(.screenshots) {
            if let issue = model.captureProblem {
                Text(issue.text).foregroundStyle(Palette.warning)
            }
            session
        }
    }

    private func output(_ path: WritableKeyPath<ClickMateScreenshotSettings, Bool>) -> Binding<Bool> {
        Binding(get: { model.prefs.clickMate.screenshotSettings[keyPath: path] }, set: { requested in
            var settings = model.prefs.clickMate.screenshotSettings
            settings[keyPath: path] = requested
            guard settings.copiesToClipboard || settings.savesToDesktop else { return }
            model.change(.output(settings))
        })
    }

    @ViewBuilder private var session: some View {
        switch model.state.capture {
        case .idle, .saved, .partial:
            HStack {
                Button(Words.single.text) { model.startSelection(false) }
                Button(Words.scrollShot.text) { model.startSelection(true) }
            }
            if case .partial(let url) = model.state.capture {
                Text(Words.partialOutput.text).foregroundStyle(Palette.warning)
                Text(url.path).textSelection(.enabled)
            }
            if case .saved(let url) = model.state.capture {
                Text(Words.saved.text).foregroundStyle(Palette.success)
                if let url { Text(url.path).textSelection(.enabled) }
            }
        case .selectArea:
            Text(Words.selectArea.text)
        case .working:
            HStack {
                ProgressView(Words.capturing.text)
                Action(.cancel) { model.capture(.cancel) }
            }
        case let .scrolling(frames,height):
            Text(Words.frames.format(frames, height))
            Text(Words.scrollHint.text)
            HStack {
                Button(Words.nextFrame.text) {
                    #if MICA_ISOLATION
                    let window: NSWindow? = nil
                    #else
                    let window = NSApp.keyWindow
                    #endif
                    window?.orderOut(nil)
                    Task {
                        try? await Task.sleep(for: .milliseconds(180))
                        await model.runCapture(.append)
                        window?.makeKeyAndOrderFront(nil)
                    }
                }
                Button(Words.preview.text) { model.capture(.previewScroll) }
                Action(.cancel) { model.capture(.cancel) }
            }
        case .preview(let id):
            HStack {
                Text(Words.preview.text)
                Spacer()
                Action(.cancel) { model.capture(.cancel) }
                Button((model.captureProblem == nil ? Words.confirmShot : .retry).text) {
                    model.capture(.confirm(id))
                }
            }
            if let image = model.backend.previewImage {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .accessibilityLabel(Words.preview.text)
            }
        }
    }
}

@MainActor
final class AreaPicker {
    private var panels = [NSPanel]()
    private let completion: (CaptureArea?) -> Void
    init(completion: @escaping (CaptureArea?) -> Void) { self.completion = completion }

    func show() {
        // A global shortcut may arrive while another application owns the keyboard.
        NSApp.activate()
        for screen in NSScreen.screens {
            guard let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let panel = SelectionPanel(contentRect: screen.frame, styleMask: [.borderless],
                                       backing: .buffered, defer: false, screen: nil)
            panel.setFrame(screen.frame, display: false)
            panel.level = .screenSaver
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.isReleasedWhenClosed = false
            let surface = SelectionSurface(frame: NSRect(origin: .zero, size: screen.frame.size))
            surface.finish = { [weak self] rect in
                guard let self else { return }
                dismiss()
                completion(rect.map { CaptureArea(display: display.uint32Value, rect: $0) })
            }
            panel.contentView = surface
            panels.append(panel)
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(surface)
        }
        if panels.isEmpty { completion(nil) }
    }

    func dismiss() {
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }
}

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class SelectionSurface: NSView {
    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }
    var finish: ((CGRect?) -> Void)?
    private var origin = CGPoint.zero
    private var selection = CGRect.zero
    override func mouseDown(with event: NSEvent) {
        origin = convert(event.locationInWindow, from: nil)
        selection = .zero
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        selection = CGRect(x: min(origin.x,p.x), y: min(origin.y,p.y),
                           width: abs(origin.x-p.x), height: abs(origin.y-p.y)).integral.intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        finish?(selection.isEmpty ? nil : selection)
    }
    override func cancelOperation(_ sender: Any?) { finish?(nil) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finish?(nil) } else { super.keyDown(with: event) }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.42).setFill()
        bounds.fill()
        if !selection.isEmpty {
            NSColor.clear.setFill()
            selection.fill(using: .copy)
            NSColor.white.setStroke()
            NSBezierPath(rect: selection).stroke()
        }
        (Words.selectArea.text as NSString).draw(at: CGPoint(x: 24, y: 32), withAttributes: [
            .font: NSFont.systemFont(ofSize: 16, weight: .medium), .foregroundColor: NSColor.white,
            .backgroundColor: NSColor.black.withAlphaComponent(0.75)
        ])
    }
}
