import AppKit
import FinderSync
import OSLog

// Finder owns this object. Only the receiver and data-only menu sources are
// shared with the host. No settings process or system adapter starts here.
final class FinderSync: FIFinderSync {
    // PlugInKit may construct the extension off the main thread. A menu
    // arriving before the scheduled start uses the same lazy receiver.
    @MainActor
    private final class Presentation {
        nonisolated init() {}
        lazy var presenter = MenuPresenter()
    }

    private let presentation = Presentation()

    override init() {
        super.init()
        if Thread.isMainThread {
            MainActor.assumeIsolated { [presentation] in _ = presentation.presenter }
        } else {
            Task { @MainActor [weak presentation] in _ = presentation?.presenter }
        }
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard Thread.isMainThread else { return nil }
        // Finder's synchronous ObjC callback has no isolation annotation.
        // The menu stays on this stack, never captured by a task or sent to another queue.
        nonisolated(unsafe) var result: NSMenu?
        MainActor.assumeIsolated { [presentation] in result = presentation.presenter.menu(for: menuKind) }
        return result
    }
}

@MainActor
private final class MenuPresenter: NSObject {
    private var receiver: FinderReceiver?
    private var retry: Task<Void, Never>?
    private let logger = Logger(subsystem: "org.yuukias.mica.macos.finder", category: "receiver")

    override init() {
        super.init()
        guard let root = MicaGroup.container else { return }
        let link = FinderReceiver(groupContainer: root)
        receiver = link
        refresh()
        for event in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                      NSWorkspace.didRenameVolumeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(refresh), name: event, object: nil)
        }
    }

    @objc private func refresh() {
        retry?.cancel()
        guard let link = receiver else { return }
        do { try link.start() }
        catch {
            logger.error("Finder channel unavailable")
            retry = Task { @MainActor [weak link] in
                for delay in [1, 4, 15] {
                    do {
                        try await Task.sleep(for: .seconds(delay))
                        try link?.start()
                        return
                    } catch { if Task.isCancelled { return } }
                }
            }
        }
    }

    private func context(blank: Bool) -> FinderContext? {
        let finder = FIFinderSyncController.default()
        let selection = blank ? [] : (finder.selectedItemURLs() ?? [])
        guard let directory = finder.targetedURL() ?? selection.first?.deletingLastPathComponent(),
              blank || !selection.isEmpty else { return nil }
        return FinderContext(directory: directory, selection: selection, blank: blank)
    }

    private struct Request {
        let token: String
        let context: FinderContext
        let sequence: UInt64
    }

    func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems || menuKind == .contextualMenuForContainer,
              let link = receiver,
              let source = context(blank: menuKind == .contextualMenuForContainer) else { return nil }
        let items = link.menu(source)
        guard !items.isEmpty else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        var groups: [String: NSMenu] = [:]
        for item in items {
            guard let title = label(item, in: source) else { continue }
            let row = NSMenuItem(title: title, action: #selector(submit(_:)), keyEquivalent: "")
            row.target = self
            row.isEnabled = item.enabled
            row.representedObject = Request(token: item.token, context: source, sequence: link.sequence)
            if item.topLevel {
                menu.addItem(row)
            } else if let group = groups[item.group] {
                group.addItem(row)
            } else {
                let key = "group" + item.group.prefix(1).uppercased() + item.group.dropFirst()
                guard let heading = Words(rawValue: key)?.text else { continue }
                let parent = NSMenuItem(title: heading, action: nil, keyEquivalent: "")
                let group = NSMenu(title: heading)
                group.autoenablesItems = false
                group.addItem(row)
                parent.submenu = group
                menu.addItem(parent)
                groups[item.group] = group
            }
        }
        return menu.items.isEmpty ? nil : menu
    }

    private func label(_ item: FinderItem, in source: FinderContext) -> String? {
        switch item.titleKey {
        case "selection.cut": return Words.selectionCut.text
        case "finder.copyPath": return Words.commandCopyPOSIXPath.text
        case "finder.copyPath.single": return item.argument.map { Words.singlePath.format($0) }
        case "finder.copyPath.multiple": return Words.multiplePaths.format(source.selection.count)
        case "template":
            return item.argument.map { Words.newTemplate.format($0 == "Text File" ? Words.txt.text : $0) }
        case "openPinned": return item.argument.map { Words.openPinned.format($0) }
        default:
            guard item.titleKey.hasPrefix("command.") else { return nil }
            return Words.command(item.titleKey.dropFirst(8).description)?.text
        }
    }

    @objc private func submit(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? Request,
              let current = context(blank: action.context.blank) else { return }
        do { try receiver?.submit(action.token, from: action.context, sequence: action.sequence, current: current) }
        catch {
            logger.error("Finder request rejected")
            refresh()
        }
    }
}
