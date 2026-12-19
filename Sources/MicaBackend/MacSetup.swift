import AppKit
import ApplicationServices
import FinderSync
import ServiceManagement
import MicaCore

@MainActor
final class MacSetup: SystemSetup {
    let diskReady: () -> Bool
    let folderReady: (FinderSettings) -> Bool

    init(diskReady: @escaping () -> Bool, folderReady: @escaping (FinderSettings) -> Bool) {
        self.diskReady = diskReady
        self.folderReady = folderReady
    }

    private var agent: SMAppService { .agent(plistName: "org.yuukias.mica.macos.plist") }

    var login: LoginStatus {
        switch agent.status {
        case .enabled: .registered
        case .requiresApproval: .requiresApproval
        case .notRegistered: .disabled
        default: .unavailable
        }
    }

    func registerLogin(_ enabled: Bool) throws {
        if enabled { try agent.register() } else { try agent.unregister() }
    }

    func status(_ requirement: MicaSetupRequirement, preferences: MicaPreferences) -> MicaSetupStatus {
        let granted = switch requirement {
        case .accessibility: AXIsProcessTrusted()
        case .screenRecording: CGPreflightScreenCaptureAccess()
        case .fullDiskAccess: diskReady()
        case .finderExtension: FIFinderSyncController.isExtensionEnabled
        case .folderAccess: folderReady(preferences.clickMate.finder)
        }
        return granted ? .satisfied : .missing
    }

    func guide(_ requirement: MicaSetupRequirement) throws {
        let anchor: String
        switch requirement {
        case .accessibility: anchor = "Accessibility"
        case .screenRecording: anchor = "ScreenCapture"
        case .fullDiskAccess: anchor = "AllFiles"
        case .finderExtension: FIFinderSyncController.showExtensionManagementInterface(); return
        case .folderAccess: throw BackendError.setup(.folderAccess)
        }
        let address = "x-apple.systempreferences:com.apple.preference.security?Privacy_" + anchor
        guard let url = URL(string: address), NSWorkspace.shared.open(url) else { throw BackendError.unavailable }
    }
}

@MainActor
protocol VolumeEvents {
    func observeVolumes(_ action: @escaping Callback) -> Cancel
}

extension MacSetup: VolumeEvents {
    func observeVolumes(_ action: @escaping Callback) -> Cancel {
        let center = NSWorkspace.shared.notificationCenter
        let names = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification]
        let tokens = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { action() }
            }
        }
        return { for token in tokens { center.removeObserver(token) } }
    }
}
