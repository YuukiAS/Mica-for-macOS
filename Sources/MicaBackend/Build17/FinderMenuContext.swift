// Adapted from YuukiAS/ClickMate ad73e615 (MIT, see legacy/clickmate-core/LICENSE).
import Foundation

/// A menu-time snapshot. Container menus deliberately discard Finder's selection,
/// which can still refer to an item selected before the user clicked blank space.
struct FinderMenuContext {
    enum Kind {
        case items, container, sidebar, toolbar, unknown
    }

    let kind: Kind
    let selectedURLs: [URL]
    let targetedURL: URL?

    init(kind: Kind, selectedURLs: [URL], targetedURL: URL?) {
        self.kind = kind
        self.selectedURLs = kind == .container || kind == .unknown ? [] : selectedURLs
        self.targetedURL = targetedURL
    }

    var destinationDirectory: URL? {
        if selectedURLs.count == 1, let first = selectedURLs.first {
            return first.hasDirectoryPath ? first : first.deletingLastPathComponent()
        }
        if let first = selectedURLs.first {
            return first.deletingLastPathComponent()
        }
        return targetedURL
    }

    var actionURLs: [URL] { selectedURLs }

    var cutSelection: [URL] {
        kind == .items && selectedURLs.allSatisfy(\.isFileURL) ? selectedURLs : []
    }

    func urls(for command: MenuCommand) -> [URL] {
        if !selectedURLs.isEmpty { return selectedURLs }
        switch command {
        case .copyPOSIXPath, .copyFileURL, .copyShellPath,
             .openVSCode, .openCursor, .openBBEdit, .openSublime:
            return destinationDirectory.map { [$0] } ?? []
        default:
            return []
        }
    }

    func isValidForExecution(
        currentSelectedURLs: [URL],
        currentTargetedURL: URL?
    ) -> Bool {
        if !selectedURLs.isEmpty {
            let snapshot = Set(selectedURLs.map(\.standardizedFileURL))
            let current = Set(currentSelectedURLs.map(\.standardizedFileURL))
            // Finder supplies the selection, but its extension's sandbox may not
            // allow stat/read access. The host validates access when executing.
            return snapshot == current && selectedURLs.allSatisfy(\.isFileURL)
        }
        guard let destinationDirectory,
              targetedURL?.standardizedFileURL == currentTargetedURL?.standardizedFileURL
        else { return false }
        return destinationDirectory.isFileURL
    }
}
