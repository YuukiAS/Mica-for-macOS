import Foundation
import MicaCore
import FinderSync

public struct FinderContext: Codable, Equatable, Sendable {
    public let directory: URL
    public let selection: [URL]
    public let blank: Bool

    public init(directory: URL, selection: [URL], blank: Bool) {
        self.directory = directory
        self.selection = blank ? [] : selection
        self.blank = blank
    }

    var baseline: FinderMenuContext {
        FinderMenuContext(kind: blank ? .container : .items, selectedURLs: selection, targetedURL: directory)
    }
}

public struct FinderItem: Equatable, Sendable {
    public let token: String
    public let titleKey: String
    public let argument: String?
    public let topLevel: Bool
    public let enabled: Bool
    public let group: String
}

struct FinderSnapshot: Codable, Equatable, Sendable {
    var version = 1
    let sequence: UInt64
    let enabled: Bool
    let cut: Bool
    let settings: FinderSettings
    let order: [String]

    func menu(_ context: FinderContext, writable: Bool) -> [FinderItem] {
        guard enabled, context.blank || !context.selection.isEmpty else { return [] }
        var items: [FinderItem] = []
        func add(_ token: FinderCommandToken, key: String, group: String, id: String,
                 argument: String? = nil, write: Bool = false) {
            guard !settings.hidden.contains(id), !settings.hidden.contains(token.rawValue) else { return }
            items.append(.init(token: token.rawValue, titleKey: key, argument: argument,
                               topLevel: settings.topLevel.contains(id), enabled: !write || writable, group: group))
        }
        if cut && !context.baseline.cutSelection.isEmpty {
            add(.cutSelection, key: "selection.cut", group: "selection", id: "cut")
        }
        let commands = order.isEmpty ? MenuCommand.allCases : order.compactMap(MenuCommand.init(rawValue:))
        for command in commands {
            let group = MenuCommandGroup.group(for: command).rawValue
            if command == .newFile {
                for template in settings.fileTemplates {
                    add(.template(template.id), key: "template", group: group, id: command.rawValue,
                        argument: template.displayName, write: true)
                }
                continue
            }
            let urls = context.baseline.urls(for: command)
            if urls.isEmpty && ![.toggleHiddenFiles, .openTerminal, .openITerm].contains(command) { continue }
            if command == .editArchive && (urls.count != 1 || !["zip","jar"].contains(urls[0].pathExtension.lowercased())) { continue }
            var key = command.titleKey
            var argument: String?
            if command == .copyPOSIXPath && settings.topLevel.contains(command.rawValue) {
                if context.blank { key = "finder.copyPath" }
                else if urls.count == 1 { key = "finder.copyPath.single"; argument = urls[0].lastPathComponent }
                else { key = "finder.copyPath.multiple"; argument = String(urls.count) }
            }
            add(.command(command), key: key, group: group, id: command.rawValue, argument: argument,
                write: [.duplicateTimestamp, .createAlias, .moveToNewFolder, .compress].contains(command))
        }
        for id in settings.pinnedBundleIDs {
            add(.pinnedApplication(id), key: "openPinned", group: "openPinned", id: id, argument: id)
        }
        return items.sorted { $0.topLevel && !$1.topLevel }
    }
}

extension FinderSettings {
    var fileTemplates: [FileTemplate] {
        templates.isEmpty ? FileTemplate.defaults : templates.map {
            FileTemplate(id: $0.id, displayName: $0.name, fileExtension: $0.suffix,
                         defaultBasename: $0.basename, contents: $0.contents)
        }
    }
}

struct FinderMessage: Codable, Sendable {
    let id: UUID
    let sequence: UInt64
    let context: FinderContext
    let token: String
    let created: Date
}

public struct FinderCoverage: Codable, Equatable, Sendable {
    public let sequence: UInt64
    public let monitored: Set<URL>
    public let unavailable: Set<UUID>
}

@MainActor
protocol FinderChannel {
    func coverage() throws -> FinderCoverage?
    func acknowledge(_ coverage: FinderCoverage) throws
    func latest() throws -> FinderSnapshot?
    func publish(_ snapshot: FinderSnapshot) throws
    func submit(_ message: FinderMessage) throws
    func drain() throws -> [FinderMessage]
    func watch(_ notify: @escaping Callback) throws -> Cancel
}

// Atomic files in a host-provided App Group. The host is the only configuration
// writer. Exclusive consumption avoids replaying a file operation after restart.
@MainActor
final class SharedChannel: FinderChannel {
    let directory: URL
    init(_ root: URL) { directory = root.appendingPathComponent("MicaFinder", isDirectory: true) }
    var config: URL { directory.appendingPathComponent("settings.json") }

    func latest() throws -> FinderSnapshot? {
        do {
            let current = try JSONDecoder().decode(FinderSnapshot.self, from: Data(contentsOf: config))
            guard current.version == 1 else { throw BackendError.incompatible }
            return current
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    private var receipt: URL { directory.appendingPathComponent("coverage.json") }

    func coverage() throws -> FinderCoverage? {
        do {
            let status = try JSONDecoder().decode(FinderCoverage.self, from: Data(contentsOf: receipt))
            guard status.sequence == (try latest()?.sequence) else { return nil }
            return status
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    func acknowledge(_ status: FinderCoverage) throws {
        guard let latest = try latest(), status.sequence == latest.sequence else {
            throw BackendError.staleCommand
        }
        // The write also wakes this receiver's directory source. Only publish
        // changes to avoid a notification loop.
        if try coverage() != status {
            try JSONEncoder().encode(status).write(to: receipt, options: .atomic)
        }
    }

    func publish(_ snapshot: FinderSnapshot) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard snapshot.sequence > (try latest()?.sequence ?? 0) else { throw BackendError.staleCommand }
        try JSONEncoder().encode(snapshot).write(to: config, options: .atomic)
    }

    func submit(_ message: FinderMessage) throws {
        guard let active = try latest(), active.enabled, message.sequence == active.sequence else {
            throw BackendError.staleCommand
        }
        let file = directory.appendingPathComponent(message.id.uuidString + ".command")
        try JSONEncoder().encode(message).write(to: file, options: .atomic)
    }

    func drain() throws -> [FinderMessage] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var result: [FinderMessage] = []
        for file in files where file.pathExtension == "command" {
            // Claim independently. Never replay a consumed command or discard
            // good neighbours because one sender left a damaged file.
            guard let data = try? Data(contentsOf: file),
                  (try? FileManager.default.removeItem(at: file)) != nil,
                  let message = try? JSONDecoder().decode(FinderMessage.self, from: data),
                  message.id.uuidString == file.deletingPathExtension().lastPathComponent else { continue }
            result.append(message)
        }
        return result.sorted { $0.created < $1.created }
    }

    func watch(_ notify: @escaping Callback) throws -> Cancel {
        // Finder may launch the receiver before the app has ever published.
        // Watch the empty group instead of assuming settings already exist.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try FileChangeWatch.observe(directory, notify)
    }
}

@MainActor
enum FileChangeWatch {
    static func observe(_ directory: URL, _ callback: @escaping Callback) throws -> Cancel {
        let fd = open(directory.path, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { throw BackendError.unavailable }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .revoke], queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { callback() } }
        source.setCancelHandler { close(fd) }
        source.resume()
        return { source.cancel() }
    }
}

@MainActor
public final class FinderReceiver {
    private let channel: any FinderChannel
    private let folders: Folders
    private let monitor: (Set<URL>) -> Void
    private var cancel: Cancel?
    private var snapshot: FinderSnapshot?
    private var newest: UInt64 = 0
    private var scopes: [(FolderGrant, Scope)] = []
    public private(set) var monitored: Set<URL> = []
    public private(set) var issues: [UUID: BackendError] = [:]
    public private(set) var failure: BackendError?
    public var sequence: UInt64 { snapshot?.sequence ?? 0 }

    public convenience init(groupContainer: URL) {
        self.init(channel: SharedChannel(groupContainer), folders: Folders(MacFolders())) {
            FIFinderSyncController.default().directoryURLs = $0
        }
    }

    init(channel: any FinderChannel, folders: Folders, monitor: @escaping (Set<URL>) -> Void) {
        self.channel = channel
        self.folders = folders
        self.monitor = monitor
    }

    public func start() throws {
        do {
            try attach()
            try reload()
        } catch {
            clear()
            failure = error as? BackendError ?? .unavailable
            throw error
        }
    }

    private func attach() throws {
        if cancel == nil {
            cancel = try channel.watch { [weak self] in
                do {
                    guard let self else { return }
                    // Commands and acknowledgements share this directory. Do
                    // not churn security scopes for unrelated file changes.
                    if try self.channel.latest() != self.snapshot { try self.reload() }
                }
                catch {
                    self?.clear()
                    self?.failure = error as? BackendError ?? .unavailable
                }
            }
        }
    }

    public func stop() {
        cancel?()
        cancel = nil
        clear()
    }

    private func clear() {
        scopes.forEach { $0.1.close() }
        scopes = []
        issues = [:]
        monitored = []
        monitor([])
        snapshot = nil
    }

    public func reload() throws {
        do {
            failure = nil
            guard let update = try channel.latest() else { clear(); return }
            guard update.version == 1 else { throw BackendError.incompatible }
            guard update.sequence >= newest else { throw BackendError.staleCommand }
            if let snapshot, snapshot.sequence == update.sequence, snapshot != update {
                throw BackendError.staleCommand
            }
            newest = update.sequence
            clear()
            snapshot = update
            failure = nil
            guard update.enabled else {
                try channel.acknowledge(.init(sequence: sequence, monitored: [], unavailable: []))
                return
            }
            let resolved = folders.resolve(update.settings.folders)
            scopes = resolved.opened
            issues = resolved.issues
            monitored = Set(scopes.map { $0.1.directory })
            monitor(monitored)
            try channel.acknowledge(.init(sequence: sequence, monitored: monitored, unavailable: Set(issues.keys)))
        } catch {
            clear()
            failure = error as? BackendError ?? .unavailable
            throw error
        }
    }

    public func menu(_ context: FinderContext) -> [FinderItem] {
        guard let snapshot, snapshot.enabled else { return [] }
        let urls = [context.directory] + context.selection
        let checks = urls.map { folders.access($0, scopes: scopes, monitored: monitored) }
        guard checks.allSatisfy({ $0.monitored && $0.readable }) else { return [] }
        let destination = context.baseline.destinationDirectory ?? context.directory
        let access = folders.access(destination, scopes: scopes, monitored: monitored)
        return snapshot.menu(context, writable: checks[0].writable).map { item in
            guard item.token.hasPrefix("template:") else { return item }
            return FinderItem(token: item.token, titleKey: item.titleKey, argument: item.argument,
                              topLevel: item.topLevel, enabled: access.writable, group: item.group)
        }
    }

    public func submit(_ token: String, from original: FinderContext, sequence: UInt64, current: FinderContext) throws {
        guard sequence == self.sequence, original.blank == current.blank,
              original.directory.standardizedFileURL == current.directory.standardizedFileURL,
              original.baseline.isValidForExecution(currentSelectedURLs: current.selection, currentTargetedURL: current.directory),
              menu(original).contains(where: { $0.token == token && $0.enabled }) else { throw BackendError.staleCommand }
        try channel.submit(.init(id: UUID(), sequence: sequence, context: original, token: token, created: .now))
    }
}
