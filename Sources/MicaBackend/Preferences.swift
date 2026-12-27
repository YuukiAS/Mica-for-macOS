import Foundation
import MicaCore

// All app windows share the main-actor writer. Check the last accepted
// snapshot before the atomic rename, including edits outside the running app.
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
        guard try read() == old, old.revision < .max else { throw BackendError.staleOperation }
        var next = candidate
        next.schemaVersion = MicaPreferences.currentSchemaVersion
        next.revision = old.revision + 1
        do { try store.save(next) } catch { throw BackendError.saveFailed }
        return next
    }
}
