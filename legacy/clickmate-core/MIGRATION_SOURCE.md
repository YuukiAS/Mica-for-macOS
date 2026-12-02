# ClickMate core migration source

- Source repository: `YuukiAS/ClickMate`
- Validated branch: `fix/hide-dock-icon`
- Exact source commit: `ad73e61570b4a2302a8207246b172fdbc958d038`
- Validated release: `v1.3.7-yuukias.4` (build 17)
- Imported scope: quick-feature/shortcut models, Finder Cut session and generated-event policy, command/path/template models, temporary-directory-safe file creation, and the MIT license.
- The minimal package manifest, localization compile shim, and focused tests were added for this frozen subset; they are not copied product UI.
- Verify imported originals with `shasum -a 256 -c SOURCE_MANIFEST.sha256` from this directory, or diff each listed source against the exact commit.
- Finder Sync target code, Xcode project, SwiftUI views, screenshot UI, helper target, entitlements, App Group, and System Settings integration are deferred.
