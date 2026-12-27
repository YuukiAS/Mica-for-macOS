import AppKit
import SwiftUI
import MicaBackend

@main
@MainActor
enum MicaApp {
    static func main() {
        #if MICA_ISOLATION
        Isolation.preflight()
        #else
        // Refuse a misdirected inspection before touching any production service.
        guard ProcessInfo.processInfo.environment["MICA_INSPECT"] == nil else { exit(9) }
        #endif
        let app = NSApplication.shared
        let delegate = ApplicationDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

// SwiftUI's onExitCommand needs focus inside its view hierarchy. A window with
// no focused control must still allow Esc to return one level.
@MainActor
final class SettingsWindow: NSWindow {
    weak var model: SettingsModel?

    // Let controls and field editors handle their own navigation first. The
    // General page has a single vertical scroll view and no nested lists.
    override func keyDown(with event: NSEvent) {
        guard model?.page == .general, attachedSheet == nil, !(firstResponder is NSText),
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              let scroll = pageScrollView, let document = scroll.documentView else {
            return super.keyDown(with: event)
        }
        let visible = scroll.documentVisibleRect
        let start = document.bounds.minY
        let end = max(start, document.bounds.maxY - visible.height)
        let stride = max(1, visible.height - scroll.verticalPageScroll) * (document.isFlipped ? 1 : -1)
        let target: CGFloat
        switch event.keyCode {
        case 115: target = document.isFlipped ? start : end    // Home
        case 119: target = document.isFlipped ? end : start    // End
        case 116: target = visible.minY - stride                // Page Up
        case 121: target = visible.minY + stride                // Page Down
        default: return super.keyDown(with: event)
        }
        document.scroll(NSPoint(x: visible.minX, y: min(max(start, target), end)))
    }

    var pageScrollView: NSScrollView? {
        func find(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews {
                if let found = find(child) { return found }
            }
            return nil
        }
        return contentView.flatMap(find)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53,
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
           attachedSheet == nil, !(firstResponder is NSText), let model, model.page != .home {
            if !event.isARepeat { model.escape() }
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private(set) var model: SettingsModel?
    private(set) var window: NSWindow?
    private var selecting: AreaPicker?
    private var shuttingDown = false
    private var manualRequest = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        let background = CommandLine.arguments.contains("--background")
        do {
            #if MICA_ISOLATION
            let engine = try Isolation.make()
            #else
            let support = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: false)
                .appendingPathComponent("org.yuukias.mica.macos", isDirectory: true)
            let engine = try MicaBackend.production(supportDirectory: support, groupContainer: MicaGroup.container)
            #endif
            let model = SettingsModel(engine)
            self.model = model
            model.openWindow = { [weak self] in self?.showSettings() }
            model.startSelection = { [weak self] in self?.select(scroll: $0) }
            Task {
                await model.start()
                if !background || manualRequest { showSettings() }
                #if MICA_ISOLATION
                await Isolation.run(self, background: background)
                #endif
            }
        } catch {
            #if MICA_ISOLATION
            guard Isolation.env["MICA_INSPECT"] == "startupFailure" else { exit(10) }
            #endif
            // An accessory app without a backend has no reason to stay hidden.
            if background && !manualRequest {
                NSApp.terminate(nil)
            } else {
                showSettings()
                #if MICA_ISOLATION
                Task { await Isolation.closeFailureWindow(self) }
                #endif
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if !shuttingDown, window?.isVisible == true { model?.refresh() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        manualRequest = true
        if !shuttingDown { showSettings() }
        return false
    }

    @objc func showSettings() {
        if window != nil { model?.refresh() }
        if window == nil {
            let win = SettingsWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            win.model = model
            win.isReleasedWhenClosed = false
            win.title = Words.settings.text
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.delegate = self
            // The hosting view owns the window's size constraints after layout.
            func hosted<Content: View>(_ content: Content) -> NSView {
                let root = NSHostingView(rootView: content.frame(minWidth: 700, minHeight: 520))
                root.safeAreaRegions = []
                root.sizingOptions = [.minSize]
                return root
            }
            if let model {
                win.contentView = hosted(Settings(model: model))
            } else {
                win.contentView = hosted(Text(Words.loadError.text).padding())
            }
            win.center()
            window = win
        }
        #if MICA_ISOLATION
        // Keep the real window behind the user's windows without activating this process.
        window?.orderBack(nil)
        #else
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        #endif
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window, let model,
              case .preview = model.backend.state.capture else { return }
        // Closing a pending preview discards that image, not the running service.
        model.capture(.cancel)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { model == nil }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        if !shuttingDown {
            shuttingDown = true
            selecting?.dismiss()
            Task {
                await model.stop()
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }

    private func select(scroll: Bool) {
        guard let model, selecting == nil, model.state.activeFeatures.contains(.screenshots) else { return }
        let wasVisible = window?.isVisible == true
        window?.orderOut(nil)
        let finish: (CaptureArea?) -> Void = { [weak self] area in
            guard let self, let model = self.model else { return }
            selecting = nil
            Task {
                guard let area else {
                    _ = try? await model.backend.capture(.cancel)
                    if wasVisible && !shuttingDown { showSettings() }
                    return
                }
                do {
                    try await Task.sleep(for: .milliseconds(140))
                    guard !shuttingDown else { return }
                    try await model.backend.capture(scroll ? .begin(area) : .preview(area))
                    model.go(.screenshots)
                } catch { model.problem = SettingsModel.message(error) }
                guard !shuttingDown else { return }
                showSettings()
            }
        }
        #if MICA_ISOLATION
        finish(Isolation.cancelSelection ? nil : Isolation.area)
        #else
        let picker = AreaPicker(completion: finish)
        selecting = picker
        picker.show()
        #endif
    }

    private func installMenu() {
        let bar = NSMenu()
        let app = NSMenu(title: Words.app.text)
        let edit = NSMenu(title: Words.edit.text)
        for menu in [app, edit] {
            let parent = NSMenuItem()
            bar.addItem(parent)
            parent.submenu = menu
        }
        app.addItem(withTitle: Words.settings.text, action: #selector(showSettings), keyEquivalent: ",").target = self
        app.addItem(withTitle: Words.close.text, action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: Words.quit.text, action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let items: [(Words, String, String)] = [(.editUndo, "undo:", "z"), (.editRedo, "redo:", "Z"),
            (.editCut, "cut:", "x"), (.editCopy, "copy:", "c"), (.editPaste, "paste:", "v"), (.selectAll, "selectAll:", "a")]
        for (label, action, key) in items {
            edit.addItem(withTitle: label.text, action: Selector(action), keyEquivalent: key)
        }
        NSApp.mainMenu = bar
    }
}
