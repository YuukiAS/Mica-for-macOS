# AGENTS.md

## Scope

This repository is the sole product source of truth for **Mica for macOS**.

Mica is a small native macOS helper for focused quality-of-life fixes. Keep it narrow, auditable, easy to disable, and easy to remove.

v1.0 starts with four modules:

- Ctrl Wheel;
- Auto Quit;
- NoBadge;
- ClickMate.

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

The native candidate requires an Xcode project, an embedded Finder Sync extension, entitlements and App Group communication. The development gate below controls when implementation may start.

The intended shape is:

`Mica.app main/background process + embedded Finder Sync extension + only the minimum additional helper target proven necessary + one settings/release path`

Login-background launch must not open the settings window. Manually opening Mica should show the settings window.

Keep module state separate. Slow Auto Quit, NoBadge, Finder or file-task work must never block the Ctrl Wheel event callback. The existing ClickMate background-helper responsibilities should move into the always-running Mica process when technically safe; retain a helper only when a documented system constraint requires it.

A small compile-time module list/registry is acceptable to drive module toggles and settings sections. Do not turn it into a plugin system.

Do not introduce:

- dynamic module loading;
- a plugin marketplace;
- a general automation framework;
- a shell-script host;
- unnecessary helper processes;
- a permanent menu-bar item unless the user later asks for one.

## Current development gate

The [backend brief](docs/BACKEND.md) covers the completed offline library phase. When the user explicitly launches [Phase 1A](docs/APP.md), that instruction authorizes the Xcode project, native settings UI, executable host and embedded Finder Sync targets, entitlements, local candidate builds and isolated checks described there. Until then keep the pre-UI boundary. Keep MicaCore platform independent, inject test effects before initializing production services, reuse existing tools and build one job at a time.

For Phase 1A, [execution and review](docs/APP_REVIEW.md) is mandatory alongside the app brief. Only the explicitly designated GPT-6.3 Astra Ultra lead may finalize copy, edit the product, maintain the task's authorized development plugins, archive private evidence and push the app work branch. The lead thread personally owns all Content Selection and Clear Writing decisions, drafting, review and revisions. If a formal entry point is unavailable, the lead still applies the rules directly and records missing invocation evidence separately. Subagents, even on the same model, may only inspect, report defects with evidence or run isolated tests. They may quote frozen text verbatim but must never originate, rewrite, translate or suggest replacement copy. Independent reviews run sequentially under the same resource limits. Development plugins remain outside the product. Editing these instructions does not launch the task.

Live permissions, system changes, Mica installation, deployment and retirement of existing helpers require separate approval. Leave user data untouched.

## Settings

Persist ordinary Mica preferences under Mica's own application settings, such as `UserDefaults`.

Each top-level module must have its own toggle. ClickMate may also keep feature-level toggles where Finder Tools, Finder Cut and Screenshots require different setup or permissions.

Toggling a module off should stop its observers/event handling without deleting its saved settings. Toggling it back on should restore the module without a logout.

Auto Quit additionally owns a user-editable application allowlist.

The allowlist must:

- use bundle identifiers as stable identity;
- display friendly app names/icons when available;
- support adding an installed `.app` through a native picker;
- support removing entries;
- persist across launches;
- take effect without source-code changes.

The fresh allowlist is empty. Migration candidates are:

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

## ClickMate migration rule

Source:

- repository `YuukiAS/ClickMate`;
- branch `fix/hide-dock-icon`;
- validated build 1.3.7 build 17;
- validated commit `ad73e61570b4a2302a8207246b172fdbc958d038`;
- release `v1.3.7-yuukias.4`;
- Local Compute deployment record.

Preserve Finder menus, file utilities, archive editing, Finder Cut and optional screenshots before redesign.

The build-17 Finder Cut login-session event-posting behavior is a regression requirement.

Migrate Finder Sync as an embedded Mica extension. Attempt to absorb the old ClickMateHelper runtime into Mica's always-running main process; retain a helper only if a concrete macOS lifecycle/entitlement constraint requires it.

ClickMate permissions are feature-gated: Finder Tools → extension/folder setup, Finder Cut → Accessibility, Screenshots → Screen Recording. Full Disk Access is not requested merely because ClickMate exists.

Preserve ClickMate MIT attribution.

## Permissions

Permission/setup is gated by explicit user intent.

Login/background launch must never prompt for unrelated permissions.

Only after the user enables a module or ClickMate sub-feature:

1. check the permission/setup needed by that feature;
2. request it or offer an Open System Settings action;
3. show setup-required until complete;
4. keep unrelated modules active.

Disabling a feature does not attempt to revoke macOS TCC permission automatically.

Permission mapping:

- Ctrl Wheel → Accessibility/device-control;
- Auto Quit → Accessibility if required;
- NoBadge → Full Disk Access;
- ClickMate Finder Tools → Finder extension + selected-folder access;
- ClickMate Finder Cut → Accessibility;
- ClickMate Screenshots/scrolling capture → Screen Recording;
- ClickMate broader disk access → Full Disk Access only when validated diagnostics show it is actually needed.

Offline verification must never alter TCC state, enable extensions, open System Settings or trigger permission prompts.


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
8. perform ClickMate Finder-menu/Finder-Cut regression with only the enabled feature permissions;
9. retire each legacy component only after its Mica replacement passes.

Keep logs low-volume and operational. Never log document titles, user text, window contents, credentials, or raw input events.
