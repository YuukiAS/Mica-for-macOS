import Darwin
import Foundation
import MicaCore

// All app saves pass through this writer. The main actor serializes one
// instance, while the sidecar spans processes and survives atomic replacement.
@MainActor
final class PreferenceWriter {
    let store: any MicaPreferencesStore
    init(_ store: any MicaPreferencesStore) { self.store = store }

    func read(requireExisting: Bool = false) throws -> MicaPreferences {
        do {
            let value: MicaPreferences
            if requireExisting, let file = store as? FileMicaPreferencesStore {
                // Only startup may interpret a missing file as a fresh install.
                value = try MicaPreferencesCodec.decode(Data(contentsOf: file.fileURL))
            } else {
                value = try store.load()
            }
            guard value.schemaVersion <= MicaPreferences.currentSchemaVersion else {
                throw BackendError.newerSchema(value.schemaVersion)
            }
            return value
        } catch is DecodingError { throw BackendError.corruptPreferences }
        catch let failure as BackendError { throw failure }
        catch { throw BackendError.readFailed }
    }

    func commit(_ candidate: MicaPreferences, replacing old: MicaPreferences) throws -> MicaPreferences {
        if let file = store as? FileMicaPreferencesStore {
            let descriptor = try lock(file.fileURL)
            defer { Darwin.close(descriptor) }
            return try compareAndSave(candidate, replacing: old)
        }
        return try compareAndSave(candidate, replacing: old)
    }

    private func lock(_ url: URL) throws -> Int32 {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
        } catch { throw BackendError.saveFailed }
        // Never unlink this file. A new inode would let a second writer in.
        // The kernel drops the exclusive lock on close or process exit.
        let flags = O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_EXLOCK | O_NONBLOCK
        let fd = Darwin.open(url.appendingPathExtension("lock").path, flags, mode_t(0o600))
        guard fd >= 0 else {
            throw errno == EWOULDBLOCK ? BackendError.saveBusy : BackendError.saveFailed
        }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            Darwin.close(fd)
            throw BackendError.saveFailed
        }
        return fd
    }

    private func compareAndSave(_ candidate: MicaPreferences, replacing old: MicaPreferences) throws -> MicaPreferences {
        guard try read() == old, old.revision < .max else { throw BackendError.staleOperation }
        #if MICA_ISOLATION
        try Inspection.afterPreferenceComparison?()
        #endif
        var next = candidate
        next.schemaVersion = MicaPreferences.currentSchemaVersion
        next.revision = old.revision + 1
        do { try store.save(next) } catch { throw BackendError.saveFailed }
        return next
    }
}
