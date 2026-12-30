import Foundation

enum Words: String, CaseIterable {
    case folderAccess
    case folders
    case choose
    case readOnly
    case readWrite
    case contextMenu
    case visible
    case pending
    case canCopy
    case copyPath
    case newFile
    case canCreate
    case notWritable
    case readHint
    case copied
    case noAccess
    case folderEmpty
    case removeFolder
    case removeNamedFolder
    case undoNamedFolder
    case redoNamedFolder
    case unavailable
    case notCovered
    case waitFinder
    case offline
    case offlineHint
    case wrongVolume
    case recheck
    case expired
    case renew
    case renewHint
    case app
    case settings
    case general
    case back
    case overview
    case close
    case quit
    case cancel
    case done
    case save
    case remove
    case retry
    case undoSetting
    case redoSetting
    case loading
    case edit
    case editUndo
    case editRedo
    case editCut
    case editCopy
    case editPaste
    case selectAll
    case openSettings
    case setupAction
    case enable
    case configure
    case removeItem
    case chooseItem
    case attention
    case others
    case modules
    case actual
    case config
    case enabled
    case wheel
    case autoQuit
    case badges
    case click
    case wheelDetail
    case quitDetail
    case badgeDetail
    case clickDetail
    case off
    case on
    case inactive
    case partial
    case noFeatures
    case folderIssues
    case limited
    case noSelection
    case emptyScope
    case access
    case checkAccess
    case ax
    case disk
    case screen
    case finderExtension
    case missing
    case allowed
    case needsSetup
    case noChecks
    case impact
    case diskHint
    case screenHint
    case wheelHint
    case quitHint
    case cutHint
    case extensionHint
    case folderHint
    case startup
    case login
    case loginHint
    case registered
    case notRegistered
    case approval
    case unknown
    case tools
    case preferences
    case shortcuts
    case shortcut
    case conflict
    case changeShortcut
    case shortcutHint
    case zoom
    case control
    case edge
    case acrobat
    case zoomHint
    case otherApps
    case scroll
    case list
    case lastWindow
    case autoRule
    case autoHint
    case emptyApps
    case emptyHint
    case addApp
    case exclude
    case resume
    case excluded
    case watch
    case excludeApp
    case resumeApp
    case scope
    case managed
    case focus
    case doNotDisturb
    case focusOn
    case noFocus
    case badgeRule
    case restorePage
    case showRestore
    case restore
    case pendingRestore
    case restoreHint
    case hidden
    case noHidden
    case finder
    case finderTools
    case cut
    case cutDetail
    case otherTools
    case screenshots
    case shotSettings
    case parent
    case multi
    case multiHint
    case turnOn
    case enableShot
    case output
    case clipboard
    case desktop
    case single
    case scrollShot
    case selectArea
    case capturing
    case nextFrame
    case scrollHint
    case frames
    case preview
    case confirmShot
    case saved
    case task
    case processing
    case progress
    case someFailed
    case cancelled
    case finished
    case undoMove
    case archive
    case readEntry
    case reloadEntry
    case confirmReloadEntry
    case entry
    case replace
    case replaceHint
    case entryText
    case invalidText
    case menuSettings
    case topLevel
    case showMenu
    case templates
    case templateName
    case baseName
    case suffix
    case body
    case addTemplate
    case pinned
    case standard
    case loadError
    case saveBusy
    case saveError
    case future
    case invalid
    case stale
    case preferencesChanged
    case reloadSettings
    case reloadFailed
    case registration
    case notReady
    case container
    case incompatible
    case clipError
    case selection
    case timeout
    case captureError
    case captureSaveError
    case fileError
    case failed
    case finderMenu
    case selectionCut
    case singlePath
    case multiplePaths
    case openPinned
    case newTemplate
    case txt
    case groupNewFile
    case groupCopy
    case groupOpenHere
    case groupOpenPinned
    case groupHash
    case groupFileUtilities
    case groupAdvanced
    case commandNewFile
    case commandCopyPOSIXPath
    case commandCopyFileURL
    case commandCopyShellPath
    case commandCopyFilename
    case commandCopyBasename
    case commandCopyExtension
    case commandCopyParentPath
    case commandOpenTerminal
    case commandOpenITerm
    case commandOpenVSCode
    case commandOpenCursor
    case commandOpenBBEdit
    case commandOpenSublime
    case commandSha256
    case commandSha1
    case commandMd5
    case commandRevealParent
    case commandDuplicateTimestamp
    case commandCreateAlias
    case commandMoveToNewFolder
    case commandCompress
    case commandEditArchive
    case commandMetadata
    case commandImageDimensions
    case commandToggleHiddenFiles

    case partialOutput
    case outputHint
    case hiddenCommand
    case axUsage
    case showCommand
    case promoteCommand
    case archiveBusy
    case archiveMissing
    case archiveChanged
    case changedEntry

    case groupSelection
    case movedItems
    case undoNamedMove
    case retryNamedMove
    case firstMoveItem
    case pendingMoveCount
    case retryUndo
    case moveCurrent
    case moveOriginal
    case moveOccupied
    case moveChanged
    case moveUnavailable
    case recordingReady
    case lostAccess
    case saving

    case discardDraft
    case confirmDiscard

    private static let strings: [String: String] = {
        guard let url = Bundle.main.url(forResource: "Copy", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let values = try? JSONDecoder().decode([String: String].self, from: data),
              Set(values.keys) == Set(allCases.map(\.rawValue))
        else { preconditionFailure("Invalid Copy.json") }
        return values
    }()

    var text: String { Self.strings[rawValue]! }

    func format(_ values: CVarArg...) -> String {
        String(format: text, locale: Locale(identifier: "zh-Hans"), arguments: values)
    }
}

enum MicaGroup {
    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.org.yuukias.mica.macos")
    }
}

extension Words {
    static func command(_ id: String) -> Words? {
        if id == "cut" { return .selectionCut }
        return Words(rawValue: "command" + id.prefix(1).uppercased() + id.dropFirst())
    }
}
