# Mica Core Contract

This contract is the UI- and platform-independent integration boundary for the later Mica app. [MicaBackend](BACKEND_ACCEPTANCE.md) owns orchestration and adapters. MicaCore alone performs no permission request, System Settings navigation, Finder extension work, application termination, event posting, badge write, screenshot, installation, or deployment.

## Module and feature identity

`MicaModuleID` has four stable values: `ctrlWheel`, `autoQuit`, `noBadge`, and `clickMate`.

`ClickMateFeatureID` has three independently gated values: `finderTools`, `finderCut`, and `screenshots`.

`MicaPreferences.modules` records user intent for the four top-level modules. `MicaPreferences.clickMate.features` records ClickMate sub-feature intent. Fresh-install defaults disable every module and sub-feature; stored configuration remains intact when a toggle is disabled.

## Runtime state and setup readiness

Core returns `MicaRuntimeState` rather than UI text:

- `disabled`
- `active`
- `setupRequired(Set<MicaSetupRequirement>)`
- `degraded(Set<MicaRuntimeIssue>)`

Setup requirements are `accessibility`, `fullDiskAccess`, `screenRecording`, `finderExtension`, and `folderAccess`.

| Feature | Requirements checked after enable |
| --- | --- |
| Ctrl Wheel | Accessibility |
| Auto Quit | Accessibility |
| NoBadge | Full Disk Access |
| ClickMate Finder Tools | Finder extension and folder access |
| ClickMate Finder Cut | Accessibility |
| ClickMate Screenshots | Screen Recording |

A disabled feature returns `disabled` without consulting its setup status. Enabling a feature checks only its requirements; missing setup in one feature does not change unrelated runtime states. Disabling stops future handling but does not revoke system permission.

An isolated core query looks like this. The application calls MicaBackend instead.

```swift
var core = MicaCore(runtimeContext: currentRuntimeContext)
let state = core.setModuleEnabled(.autoQuit, true)
```

`state` is either `active`, `setupRequired([.accessibility])`, or a structured degraded state. The UI may explain the returned state, but it must not duplicate permission mapping as separate product logic.

## Preferences schema

`MicaPreferences` is `Codable` and contains:

- `schemaVersion`;
- four top-level module toggles;
- revision for serialized updates and login intent;
- Auto Quit bundle-ID allowlist and temporary exclusions;
- NoBadge managed applications and selected Focus identifiers;
- ClickMate feature toggles, shortcuts, screenshot settings, Finder settings, scoped folder grants and migration payload.

Missing fields decode to safe disabled/empty defaults. Unknown object fields are ignored while known fields and a future schema version remain readable. `MemoryMicaPreferencesStore` and `FileMicaPreferencesStore` provide UI-independent storage seams.

The Mac mini WeChat + Do Not Disturb configuration is available only as `NoBadgeConfiguration.macMiniMigrationPreset`; it is not a public fresh-install default. Auto Quit's Preview, Markdown Preview, and IINA identifiers are migration candidates, not an enabled fresh-install allowlist.

## Ctrl Wheel policy

`CtrlWheelPolicyEngine.decide(_:)` accepts a `CtrlWheelSample` and returns `passThrough`, `consume`, or `requestZoom(CtrlWheelOutputRequest)`.

The policy owns target recognition, per-application thresholds, cooldowns, gesture segmentation, inertia filtering, direction, mixed-axis passthrough, and disabled-module passthrough. `CtrlWheelOutputRequest.isStillValid(...)` expresses the required second Control/frontmost-PID/frontmost-bundle check. The backend event adapter constructs and posts the actual Command-only key events.

## Auto Quit state machine

`AutoQuitStateMachine` owns allowlist, PID, arming, pending recheck, and termination-request state. Platform observations enter as `AutoQuitProcessSnapshot`; minimized real windows still count as windows.

Core may emit:

- `attach`
- `scheduleRecheck` with the fixed 600 ms delay
- `cancelRecheck`
- `requestTerminate`
- `clear`

The platform adapter owns process discovery, AX observation, timers, and normal `NSRunningApplication.terminate()` execution. It must feed the recheck result back into the same state machine rather than terminate directly from a window-close event.

## NoBadge configuration

`NoBadgeConfiguration` stores managed bundle IDs and selected Focus identifiers. `NoBadgeCoreAdapter` is retained for compatibility with the frozen `legacy/nobadge-core` implementation. The backend adapter owns Focus observation, compatibility checks, notification-preference access, transactional recovery, and restoration execution.

Suppression requires explicit enablement, compatibility and Full Disk Access. Disabling stops observation and restores journaled changes when safe. Pending recovery remains visible while disabled. Explicit recovery requires the same compatibility and permission checks.

## ClickMate backend contract

`ClickMateConfiguration` stores sub-feature toggles, Finder Cut and screenshot shortcuts, screenshot output preferences, menu command IDs, and opaque selected-folder migration references. `ClickMateCoreAdapter` remains available for compatibility.

The frozen `legacy/clickmate-core` package preserves shortcut validation, duplicate-conflict handling, Finder Cut session state, generated-event marker, session event tap, Command modifiers, 350 ms copy wait, pasteboard invalidation, selection matching, and pure command/path/template helpers.

The [backend brief](BACKEND.md) governs the separate SwiftPM adapter library and injected tests. See [build 17 attribution and integration](BUILD17.md). The later Xcode integration owns signed targets, App Group configuration and live access to Finder, Accessibility and Screen Recording.

## Deferred platform actions

The following remain outside MicaCore. Compiling adapter code does not authorize executing these actions or creating app targets:

- Xcode project and app/extension/helper targets;
- SwiftUI/AppKit settings UI and visual design;
- entitlements and App Group;
- TCC checks or requests, System Settings links, and extension enablement;
- real event taps, application termination, badge writes, screenshots, Finder operations, and file actions outside test temporary directories;
- LaunchAgent, installer, app bundle, deployment, and real-device regression.
