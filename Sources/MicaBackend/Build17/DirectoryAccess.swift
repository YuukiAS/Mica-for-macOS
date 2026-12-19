// Adapted from YuukiAS/ClickMate ad73e615 (MIT, see legacy/clickmate-core/LICENSE).
import Darwin
import Foundation

/// Carries the original failure across background file tasks without guessing from localized text.
struct FileAccessFailure: Equatable, Sendable {
    let domain: String
    let code: Int
    let isPermissionDenied: Bool
    let fileURL: URL?

    init(_ error: Error) {
        var current = error as NSError
        var visited = Set<ObjectIdentifier>()
        var denied = false
        var failingURL: URL?
        var permissionError: NSError?
        while visited.insert(ObjectIdentifier(current)).inserted {
            if let path = current.userInfo[NSFilePathErrorKey] as? String {
                failingURL = URL(fileURLWithPath: path)
            } else if let url = current.userInfo[NSURLErrorKey] as? URL, url.isFileURL {
                failingURL = url
            }
            if (current.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains(current.code))
                || (current.domain == NSCocoaErrorDomain && [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(current.code)) {
                denied = true
                permissionError = current
            }
            guard let underlying = current.userInfo[NSUnderlyingErrorKey] as? NSError else { break }
            current = underlying
        }
        let reported = permissionError ?? (error as NSError)
        domain = reported.domain
        code = reported.code
        isPermissionDenied = denied
        fileURL = failingURL
    }

    func directoryURL(fallback: URL) -> URL {
        guard let fileURL, fileURL.standardizedFileURL != fallback.standardizedFileURL else { return fallback }
        return fileURL.hasDirectoryPath ? fileURL : fileURL.deletingLastPathComponent()
    }
}
