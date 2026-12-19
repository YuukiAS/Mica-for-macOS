import Foundation
import MicaCore

public enum BackendError: Error, Equatable, Sendable {
    case corruptPreferences, newerSchema(Int), readFailed, saveFailed, staleOperation
    case notStarted, unavailable, invalidConfiguration, shortcutConflict, registration
    case setup(MicaSetupRequirement), recoveryPending, incompatible, invalidSnapshot
    case offline, wrongVolume, staleBookmark, outsideGrant, readOnly, staleCommand
    case clipboard, selection, timeout, capture, cancelled, fileOperation
}

// All app windows share the main-actor writer. Check the last accepted
// snapshot before the atomic rename, including edits outside the running app.
@MainActor
final class PreferenceWriter {
    let store: any MicaPreferencesStore
    init(_ store: any MicaPreferencesStore) { self.store = store }

    func read() throws -> MicaPreferences {
        do {
            let value = try store.load()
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
