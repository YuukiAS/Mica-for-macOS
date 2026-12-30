import Foundation
import MicaCore

typealias Cancel = @MainActor () -> Void
typealias Callback = @MainActor @Sendable () -> Void

public enum BackendError: Error, Equatable, Sendable {
    case corruptPreferences, newerSchema(Int), readFailed, saveFailed, saveBusy, staleOperation
    case missingContainer, notStarted, unavailable, invalidConfiguration, shortcutConflict, registration
    case setup(MicaSetupRequirement), recoveryPending, incompatible, invalidSnapshot
    case offline, wrongVolume, staleBookmark, outsideGrant, readOnly, staleCommand
    case archiveBusy, archiveMissing, archiveChanged, changedEntry
    case clipboard, selection, timeout, capture, captureSave, cancelled, fileOperation
}
