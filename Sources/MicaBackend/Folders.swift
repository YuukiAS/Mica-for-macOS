import Foundation
import MicaCore

public struct DirectoryAccess: Equatable, Sendable {
    public var monitored = false
    public var readable = false
    public var writable = false
    public var problem: BackendError?
    public var grantID: UUID?
    public init() {}
}

@MainActor
final class Scope {
    let directory: URL
    let volume: String
    private let finish: () -> Void

    init(_ directory: URL, _ volume: String, finish: @escaping () -> Void) {
        self.directory = directory
        self.volume = volume
        self.finish = finish
    }
    func close() { finish() }
}

@MainActor
protocol FolderSystem {
    func grant(_ directory: URL, id: UUID) throws -> FolderGrant
    func open(_ grant: FolderGrant) throws -> Scope
    func inspect(_ url: URL) throws -> (volume: String, readable: Bool, writable: Bool)
}

struct MacFolders: FolderSystem {
    func inspect(_ url: URL) throws -> (volume: String, readable: Bool, writable: Bool) {
        let values = try url.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeIsReadOnlyKey, .isDirectoryKey])
        guard let identity = values.volumeUUIDString else { throw BackendError.wrongVolume }
        let manager = FileManager.default
        let readable = manager.isReadableFile(atPath: url.path)
            && (values.isDirectory != true || manager.isExecutableFile(atPath: url.path))
        return (identity, readable, values.volumeIsReadOnly != true && manager.isWritableFile(atPath: url.path))
    }

    func grant(_ directory: URL, id: UUID) throws -> FolderGrant {
        guard directory.isFileURL,
              try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw BackendError.outsideGrant
        }
        let canonical = directory.resolvingSymlinksInPath()
        let bookmark = try canonical.bookmarkData(options: .withSecurityScope,
            includingResourceValuesForKeys: [.volumeUUIDStringKey], relativeTo: nil)
        return FolderGrant(id: id, directory: canonical, volume: try inspect(canonical).volume, bookmark: bookmark)
    }

    func open(_ grant: FolderGrant) throws -> Scope {
        var stale = false
        let url: URL
        do {
            url = try URL(resolvingBookmarkData: grant.bookmark,
                          options: [.withSecurityScope, .withoutUI, .withoutMounting],
                          relativeTo: nil, bookmarkDataIsStale: &stale)
        } catch {
            let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeUUIDStringKey],
                                                                 options: []) ?? []
            let present = volumes.contains { (try? $0.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) == grant.volume }
            throw present ? BackendError.staleBookmark : BackendError.offline
        }
        guard !stale, url.startAccessingSecurityScopedResource() else { throw BackendError.staleBookmark }
        do {
            let canonical = url.resolvingSymlinksInPath()
            let info = try inspect(canonical)
            guard info.volume == grant.volume else { throw BackendError.wrongVolume }
            guard try canonical.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                throw BackendError.staleBookmark
            }
            return Scope(canonical, info.volume) { url.stopAccessingSecurityScopedResource() }
        } catch { url.stopAccessingSecurityScopedResource(); throw error }
    }
}

@MainActor
final class Folders {
    let system: any FolderSystem
    init(_ system: any FolderSystem) { self.system = system }

    private func contains(_ parent: URL, _ child: URL) -> Bool {
        child.standardizedFileURL.pathComponents.starts(with: parent.standardizedFileURL.pathComponents)
    }

    func selecting(_ urls: [URL], in existing: [FolderGrant], replacing id: UUID? = nil) throws -> [FolderGrant] {
        guard !urls.isEmpty else { throw BackendError.cancelled }
        if let id, urls.count != 1 || !existing.contains(where: { $0.id == id }) { throw BackendError.staleOperation }
        var next = existing.filter { $0.id != id }
        for url in urls {
            let grant = try system.grant(url, id: id ?? UUID())
            let scope = try system.open(grant)
            defer { scope.close() }
            let info = try system.inspect(scope.directory)
            guard grant.volume == scope.volume, info.volume == grant.volume, info.readable else {
                throw BackendError.outsideGrant
            }
            if id != nil {
                next.append(grant)
                continue
            }
            if next.contains(where: { candidate in
                guard candidate.volume == grant.volume, let parent = try? system.open(candidate) else { return false }
                defer { parent.close() }
                return contains(parent.directory, scope.directory)
                    && access(scope.directory, scopes: [(candidate, parent)], monitored: []).readable
            }) { continue }
            next.removeAll { child in
                child.volume == grant.volume && contains(scope.directory, child.directory)
                    && access(child.directory, scopes: [(grant, scope)], monitored: []).readable
            }
            next.append(grant)
        }
        return next
    }

    func resolve(_ grants: [FolderGrant]) -> (opened: [(FolderGrant, Scope)], issues: [UUID: BackendError]) {
        var opened: [(FolderGrant, Scope)] = []
        var issues: [UUID: BackendError] = [:]
        for grant in grants {
            do {
                let scope = try system.open(grant)
                guard scope.volume == grant.volume else { scope.close(); throw BackendError.wrongVolume }
                opened.append((grant, scope))
            } catch { issues[grant.id] = error as? BackendError ?? .staleBookmark }
        }
        return (opened, issues)
    }

    func access(_ url: URL, scopes: [(FolderGrant, Scope)], monitored: Set<URL>) -> DirectoryAccess {
        var result = DirectoryAccess()
        result.monitored = monitored.contains { contains($0, url) }
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else {
            result.problem = .outsideGrant
            return result
        }
        let canonical = url.resolvingSymlinksInPath()
        for (grant, scope) in scopes {
            guard contains(scope.directory, canonical) else { continue }
            do {
                let info = try system.inspect(canonical)
                guard info.volume == grant.volume else { result.problem = .wrongVolume; continue }
                result.grantID = grant.id
                result.readable = info.readable
                result.writable = info.readable && info.writable
                result.problem = !info.readable ? .outsideGrant : (!info.writable ? .readOnly : nil)
                if result.writable { return result }
            } catch { result.problem = error as? BackendError ?? .outsideGrant }
        }
        if result.grantID == nil && result.problem == nil { result.problem = .outsideGrant }
        return result
    }

    func snapshot(_ settings: FinderSettings, monitored: Set<URL>) -> [UUID: DirectoryAccess] {
        let resolved = resolve(settings.folders)
        defer { resolved.opened.forEach { $0.1.close() } }
        var result: [UUID: DirectoryAccess] = [:]
        for (grant, scope) in resolved.opened {
            result[grant.id] = access(scope.directory, scopes: [(grant, scope)], monitored: monitored)
        }
        for (id, issue) in resolved.issues {
            var unavailable = DirectoryAccess()
            unavailable.problem = issue
            unavailable.grantID = id
            result[id] = unavailable
        }
        return result
    }

    func diagnose(_ url: URL, settings: FinderSettings, monitored: Set<URL>) -> DirectoryAccess {
        let resolved = resolve(settings.folders)
        defer { resolved.opened.forEach { $0.1.close() } }
        var report = access(url, scopes: resolved.opened, monitored: monitored)
        if report.grantID == nil {
            for grant in settings.folders where contains(grant.directory, url) {
                if let problem = resolved.issues[grant.id] {
                    report.grantID = grant.id
                    report.problem = problem
                }
            }
        }
        return report
    }

    func available(_ settings: FinderSettings) -> Bool {
        let resolved = resolve(settings.folders)
        defer { resolved.opened.forEach { $0.1.close() } }
        return resolved.opened.contains { access($0.1.directory, scopes: [$0], monitored: []).readable }
    }
}
