# AGENTS.md

## Scope

This repository is the sole product source of truth for **Mica for macOS**.

Mica is a small native macOS helper for focused quality-of-life fixes. Keep it narrow, auditable, easy to disable, and easy to remove.

v1.0 starts with three modules:

- Ctrl Wheel;
- Auto Quit;
- NoBadge.

Future small modules may be added only after a real user need appears.

Every feature module must expose an independent user-facing enable/disable toggle.

Do not add unrelated macOS automation merely because it could technically run in the same process.

## Product identity

Keep these identities stable unless the user explicitly approves a migration:

- product name: `Mica for macOS`
- app display name: `Mica`
- app bundle: `Mica.app`
- bundle identifier: `org.yuukias.mica.macos`
- LaunchAgent label: `org.yuukias.mica.macos`
- planned install path: `~/Applications/Mica.app`

## Architecture

Prefer one lightweight Swift/AppKit process with independent internal modules.

The intended shape is:

`one LSUIElement app + one user LaunchAgent + one fixed TCC identity + one minimal settings window + one logging/install/release path`

Login-background launch must not open the settings window. Manually opening Mica should show the settings window.

Keep module state separate. Slow Auto Quit work must never block the Ctrl Wheel event callback.

A small compile-time module list/registry is acceptable to drive module toggles and settings sections. Do not turn it into a plugin system.

Do not introduce:

- dynamic module loading;
- a plugin marketplace;
- a general automation framework;
- a shell-script host;
- subprocess isolation unless a real fault requires it;
- a permanent menu-bar item unless the user later asks for one;
- Xcode project or Swift Package solely for abstraction if direct `swiftc` remains sufficient.

## Settings

Persist ordinary Mica preferences under Mica's own application settings, such as `UserDefaults`.

Each module must have its own toggle.

Toggling a module off should stop its observers/event handling without deleting its saved settings. Toggling it back on should restore the module without a logout.

Auto Quit additionally owns a user-editable application allowlist.

The allowlist must:

- use bundle identifiers as stable identity;
- display friendly app names/icons when available;
- support adding an installed `.app` through a native picker;
- support removing entries;
- persist across launches;
- take effect without source-code changes.

Initial/default Auto Quit candidates are:

- Preview: `com.apple.Preview`
- Markdown Preview: `doc.md-preview`
- IINA: `com.colliderli.iina`

NoBadge owns its managed-app and selected-Focus settings. The Mac mini migration baseline is WeChat (`com.tencent.xinWeChat`) following Do Not Disturb.

## Ctrl Wheel migration rule

The Ctrl Wheel snapshot in `legacy/ctrl-wheel/`, imported from `YuukiAS/Local_Compute_Infrastructure/macos/ctrl-wheel/`, is the already validated implementation currently represented by the legacy Mac mini deployment.

During migration:

- preserve its behavior before refactoring;
- preserve application-specific thresholds, cooldowns, gesture segmentation, inertia filtering, foreground/control-state rechecks, and ordinary-scroll passthrough;
- keep the existing deployed Ctrl Wheel running until Mica has passed real-device regression testing;
- do not change the old installation during offline implementation phases.

Ctrl Wheel must be independently toggleable in Mica.

## Auto Quit rule

Auto Quit targets are configurable, not hard-coded to a permanent fixed list.

For every selected target, a process must first be observed with at least one real window before becoming armed.

After the last real window disappears, wait about 600 ms and recheck the same process. Quit only if it is still running and still has zero real windows.

Minimizing, hiding, changing Spaces, or losing focus must not trigger a quit.

Use normal application termination semantics. Do not use `kill`, `killall`, or modify target application binaries.

Removing an app from the allowlist stops future Auto Quit handling for that app. Disabling the Auto Quit module stops monitoring while preserving the saved allowlist.

## NoBadge migration rule

Migration sources are `YuukiAS/NoBadge`, validated deployed commit `795f37f02bb6b05f4813bc0e86e3616f3a093ff1`, and the Local Compute deployment record.

Preserve Focus decoding, badge hide/restore policy, compatibility checks, restoration journal and recovery behavior before refactoring. Do not reimplement private notification-preference mutation from scratch if the validated core can be migrated.

Mica does not inherit standalone NoBadge concerns such as Sparkle/self-update, purchase/license UI, review prompts, menu-bar lifecycle or standalone login startup.

NoBadge must be independently toggleable. Turning it off must leave badges restored or recovery pending. Copied/adapted NoBadge code must preserve MIT attribution/license requirements.

## Permissions

Use the minimum macOS permissions needed for each module.

Ctrl Wheel requires Accessibility/device-control permission. Auto Quit may require Accessibility. NoBadge requires Full Disk Access.

Missing Full Disk Access must affect only NoBadge. Missing Accessibility must not corrupt NoBadge recovery state.

Do not proactively open System Settings or trigger permission prompts during offline verification.

Tests and `verify.sh` must not alter TCC state or terminate real user applications.

## Repository boundaries

This repository owns:

- source code;
- tests;
- settings UI and persistent Mica preferences;
- app identity and plist files;
- LaunchAgent template;
- install/update/uninstall/verify scripts;
- product documentation;
- release packaging, tags, and GitHub Releases.

`YuukiAS/Local_Compute_Infrastructure` owns only machine-specific deployment facts after migration: installed version, actual permission state, startup state, validation evidence, and recovery notes.

Do not copy unrelated machine governance into this repository.

Explicitly out of scope:

- UU Remote / UU session / UUFlow / snug;
- Karabiner-Elements;
- BetterDisplay;
- AltTab;
- Sleight;
- ClickMate;
 - Edge update governance;
- local AI/agent services;
- storage/network/Finder/system-settings governance.

Third-party apps may be Auto Quit targets without becoming Mica-owned software.

## Safety and verification

Do not install or replace the deployed helper during an offline implementation phase.

Before any real migration:

1. build and verify the candidate;
2. retain a working rollback path to the old Ctrl Wheel;
3. perform Ctrl Wheel regression first;
4. validate module toggles;
5. perform Auto Quit regression;
6. validate Auto Quit add/remove behavior;
7. perform NoBadge hide/restore and recovery regression;
8. retire old Ctrl Wheel and standalone NoBadge only after their Mica replacements pass.

Keep logs low-volume and operational. Never log document titles, user text, window contents, credentials, or raw input events.
