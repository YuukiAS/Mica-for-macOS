# Mica for macOS ROADMAP

## Current decision

Mica for macOS is the standalone product owner for the small native macOS helpers previously planned or implemented inside `YuukiAS/Local_Compute_Infrastructure`.

v1.0 starts with three modules:

- **Ctrl Wheel** — migrate the already validated Edge / Acrobat `Control + wheel` behavior.
- **Auto Quit** — automatically quit user-selected macOS apps after their last real window is closed.
- **NoBadge** — follow selected Focus modes and suppress/restore selected Dock notification badges using the validated NoBadge behavior as the migration baseline.

The product is intentionally extensible at the feature level: future small macOS quality-of-life modules may be added when a real need appears. Each module must have its own user-facing enable/disable toggle. This is not a plugin framework and does not imply dynamic module loading.

## Product identity

Frozen unless the user explicitly changes it:

- product: **Mica for macOS**
- app display name: **Mica**
- repository: `YuukiAS/Mica-for-macOS`
- app bundle: `Mica.app`
- install path: `~/Applications/Mica.app`
- bundle identifier: `org.yuukias.mica.macos`
- LaunchAgent label: `org.yuukias.mica.macos`

The new identity intentionally replaces the historical Ctrl Wheel identity `org.yuukias.acrobat-ctrl-wheel`. The Mac mini is therefore expected to require one new Accessibility authorization during the controlled migration phase.

## Ownership boundary

### This repository owns

- Swift source;
- Ctrl Wheel, Auto Quit and future Mica modules;
- settings UI and persisted Mica preferences;
- tests;
- app/LaunchAgent identity;
- build/install/update/uninstall/verify scripts;
- user-facing documentation;
- tags, release packaging and GitHub Releases.

### Local_Compute_Infrastructure owns

Only machine facts after migration:

- installed Mica version;
- actual install path;
- actual Accessibility/TCC state;
- login-start state;
- Mac mini validation evidence;
- recovery/uninstall notes;
- pointer back to this repository.

The validated old Ctrl Wheel product implementation is preserved in this repository under `legacy/ctrl-wheel/`. Local Compute retains only machine-specific facts about the still-running legacy deployment. New Mica product development happens here.

## Settings model

Mica remains a lightweight background app, but it has a minimal settings window.

Launch behavior:

- when started by the login LaunchAgent, Mica runs in background mode without opening a window;
- when the user manually opens `Mica.app`, Mica shows its settings window;
- no permanent menu-bar item is required for v1.0.

The settings window exposes one section per feature module.

Every module must have an independent toggle:

- **Ctrl Wheel**: on/off;
- **Auto Quit**: on/off;
- **NoBadge**: on/off;
- future modules: the same pattern.

Turning a module off should stop that module's observers/event handling without requiring a logout or separate daemon. Turning it on should activate the module in the existing Mica process.

Preferences should use Mica's own persistent user settings, such as `UserDefaults` under the Mica bundle identity. Machine-specific repositories must not become the source of truth for ordinary Mica feature preferences.

This settings model is intentionally small. Do not build a generic plugin manager, module marketplace, scripting UI or dynamic loader.

## Permissions model

Permissions are module-specific even though they belong to the same Mica app identity.

- Ctrl Wheel requires Accessibility / device-control permission.
- Auto Quit may require Accessibility for reliable window observation.
- NoBadge requires Full Disk Access because the validated implementation reads private Focus state and changes notification preferences.

Missing Full Disk Access must disable or report only NoBadge; Ctrl Wheel and Auto Quit must remain usable. Missing Accessibility must not corrupt NoBadge recovery state. Offline verification must never change TCC state or trigger permission prompts.

Granting Full Disk Access to Mica gives the whole Mica process that broad permission. Mica must not use it outside the NoBadge code path.

## v1.0 behavior

### Ctrl Wheel

Source of migration behavior:

`legacy/ctrl-wheel/`, imported from `YuukiAS/Local_Compute_Infrastructure/macos/ctrl-wheel/`

Targets:

- Microsoft Edge: `com.microsoft.edgemac`
- Adobe Acrobat Pro: `com.adobe.Acrobat.Pro`

Migration must preserve the already validated behavior, including:

- per-app wheel thresholds;
- cooldowns;
- gesture segmentation;
- inertia filtering;
- second foreground-app and Control-state checks before synthetic output;
- ordinary scrolling passthrough;
- horizontal/mixed-axis passthrough;
- zero behavior change in non-target apps.

The Ctrl Wheel module has its own settings toggle. Disabling Ctrl Wheel must restore ordinary scrolling behavior immediately.

Do not use migration as an excuse to redesign the validated Ctrl Wheel policy.

### Auto Quit

Auto Quit is no longer a hard-coded two-application feature. It manages a user-editable allowlist of apps.

Initial/default candidates are:

- Preview: `com.apple.Preview`
- Markdown Preview: `doc.md-preview`
- IINA: `com.colliderli.iina`

The user must be able to add or remove applications later without changing source code.

The Auto Quit settings section should provide:

- an Auto Quit on/off toggle;
- a visible list of currently allowed applications;
- add application;
- remove selected application.

Store targets by bundle identifier. Display the app name and icon when available, but do not use display names as identity.

Adding an app should use a normal macOS application picker / file chooser for `.app` bundles or another equally simple native picker. Read the selected bundle's identifier and persist it. Do not require the user to type bundle IDs manually for ordinary use.

Required semantics for every selected application:

1. A target PID must first be observed with at least one real window before it becomes armed.
2. Minimizing, hiding, changing Spaces, or losing focus must not cause a quit.
3. When the last real window disappears, wait about 600 ms.
4. Recheck the same PID.
5. If it still runs and still has zero real windows, request normal termination with `NSRunningApplication.terminate()`.
6. If a window returns during the delay, cancel the pending quit.
7. Clear state when the process exits or its PID changes.
8. Removing an app from the allowlist stops future Auto Quit handling for that app.
9. Disabling the Auto Quit module stops all Auto Quit monitoring without deleting the saved allowlist.

Do not use `kill`, `killall`, `kill -9`, or patch target applications.

### NoBadge

Migration sources:

- source repository: `YuukiAS/NoBadge`;
- validated deployed commit: `795f37f02bb6b05f4813bc0e86e3616f3a093ff1`;
- validated release: `v0.1.48-yuukias.1`;
- Mac mini deployment record: `YuukiAS/Local_Compute_Infrastructure/macos/nobadge/README.md`.

Preserve the validated Focus decoding, badge hide/restore policy, compatibility checks, restoration journal and recovery behavior before refactoring. The current Mac mini baseline is WeChat (`com.tencent.xinWeChat`) following Do Not Disturb.

Mica should migrate the NoBadge core behavior rather than reimplement private notification-preference mutation from scratch. Standalone NoBadge concerns such as Sparkle/self-update, purchase/license UI, review prompts, menu-bar lifecycle and its own Open at Login handling do not belong in Mica.

NoBadge has its own toggle. Turning it off must leave badges safely restored or recovery pending rather than stranding hidden state. Its settings should expose managed apps, selected Focus modes and permission/recovery status.

The NoBadge source is MIT licensed; copied or adapted code must preserve required attribution and license notices.

## Technical shape

v1.0 should remain:

`one LSUIElement app + one user LaunchAgent + one fixed TCC identity + independent internal modules + one minimal settings window + one logging/install/release path`

Ctrl Wheel, Auto Quit and NoBadge share the AppKit / CFRunLoop process but maintain separate state.

Auto Quit or NoBadge work must not block the Ctrl Wheel event callback. NoBadge recovery/journaling must remain transactional and independent of other module state.

The app may use a small internal module registry or explicit module list so settings toggles can start/stop modules consistently. Keep this compile-time and simple; do not create a plugin framework or dynamic loading system.

## Explicitly out of scope

- UU Remote / UU session / UUFlow / snug;
- Karabiner-Elements;
- BetterDisplay;
- AltTab;
- Sleight;
- qView / MacPacker / iTerm2 and other unrelated third-party apps;
- ClickMate;
- ncmdump and other on-demand CLIs;
- Edge update governance;
- local AI / agent services;
- Finder/network/storage/system-settings governance;
- plugin framework;
- dynamic modules;
- generic automation engine.

Third-party apps such as Preview, Markdown Preview and IINA may be Auto Quit targets; their source or configuration does not become part of Mica.

ClickMate remains separate because it owns a Finder Extension, a dedicated helper, directory-access permissions and Finder-specific regression/release behavior. Folding it into Mica would materially increase architecture and maintenance cost.

## Phase 0 — repository split and ownership freeze

Status: **DONE**

- public repository `YuukiAS/Mica-for-macOS` created;
- product name and product identity selected;
- repository README / AGENTS / ROADMAP bootstrap created;
- `YuukiAS/Mica-for-macOS` registered as the external product owner in Local Compute;
- duplicate transitional Auto Quit/Mica ROADMAP removed from Local Compute;
- validated Ctrl Wheel product source, tests and packaging snapshot imported into `legacy/ctrl-wheel/`;
- Local Compute reduced to current machine deployment facts;
- current legacy Ctrl Wheel deployment left running and not migrated;
- Auto Quit and the Mica NoBadge module are not implemented.

The next stage is Phase 1: build the unified Mica candidate from the preserved legacy baseline. License selection remains deferred until before the first public release unless the user chooses it earlier.

## Phase 1 — unified offline candidate

Goal: create a buildable, testable Mica candidate without changing the Mac mini deployment.

Work:

1. use `legacy/ctrl-wheel/` as the frozen Ctrl Wheel behavior and packaging reference;
2. import a frozen NoBadge migration baseline from validated commit `795f37f02bb6b05f4813bc0e86e3616f3a093ff1`, including the core/tests needed to preserve hide/restore and recovery behavior;
3. establish the smallest Mica app/run loop;
3. add a minimal settings window that appears on manual app open but not login-background launch;
4. implement persistent per-module toggles;
5. attach Ctrl Wheel as the first internal module with behavior preserved;
6. implement Auto Quit as the second module;
7. implement the editable Auto Quit application allowlist;
9. seed/validate the initial Auto Quit candidates Preview, Markdown Preview and IINA;
10. integrate NoBadge as the third module while removing standalone-product UI/update/licensing concerns;
11. keep Auto Quit and NoBadge policy testable without touching real apps or notification databases;
12. create one `Info.plist`, one LaunchAgent, one install/update/uninstall path and one `verify.sh`;
13. use `Mica.app` and `org.yuukias.mica.macos`;
14. run only offline verification.

Acceptance:

- original Ctrl Wheel policy tests pass;
- disabling Ctrl Wheel prevents its event transformation path;
- Auto Quit tests cover initial zero-window state, arming, multi-window state, minimized windows, delayed cancel, confirmed quit, duplicate zero events, process exit and PID replacement;
- Auto Quit allowlist tests cover add, remove, persistence and identity by bundle ID;
- disabling Auto Quit stops monitoring while preserving the configured allowlist;
- NoBadge migration tests preserve Focus detection, hide/restore decisions, journal/recovery semantics and the current WeChat + Do Not Disturb baseline;
- disabling NoBadge stops badge changes while preserving configuration and safe recovery;
- missing Full Disk Access affects only NoBadge;
- manual-open versus background-launch behavior is testable;
- app bundle builds;
- ad-hoc signature, bundle identifier and plist validation pass;
- installer/update/uninstaller logic passes offline checks;
- existing deployed Ctrl Wheel remains untouched.

## Phase 2 — controlled Mac mini migration

Goal: replace the deployed Ctrl Wheel and standalone NoBadge with one Mica installation, then validate all three modules and settings behavior.

Sequence:

1. build and verify the Phase 1 candidate;
2. install `~/Applications/Mica.app`;
3. stop the old Ctrl Wheel LaunchAgent;
4. start Mica;
5. if macOS requires it, user authorizes the fixed Mica app for Accessibility;
6. regress Ctrl Wheel first;
7. validate module toggles;
8. validate Auto Quit with Preview, Markdown Preview and IINA;
9. validate add/remove application behavior;
10. authorize Full Disk Access when enabling NoBadge;
11. validate NoBadge with WeChat + Do Not Disturb, including restoration/recovery;
12. retire the old Ctrl Wheel and standalone NoBadge only after their Mica replacements pass.

Ctrl Wheel real-device checks:

- Edge zoom in/out;
- Acrobat zoom in/out;
- ordinary wheel behavior;
- immediate ordinary scrolling after Control release;
- no change in non-target apps;
- toggle off restores ordinary behavior;
- toggle on restores Ctrl Wheel behavior.

Auto Quit real-device checks:

- Preview, Markdown Preview and IINA remain running while a real window exists;
- minimizing the last window does not quit;
- closing one of multiple windows does not quit;
- closing the last real window triggers normal termination after the recheck;
- recreating a window during the delay cancels termination;
- relaunch attaches correctly;
- non-target/unlisted apps are unchanged;
- removing a listed app disables Auto Quit for that app;
- adding an app enables Auto Quit without a code change;
- toggling Auto Quit off stops handling but keeps the list;
- toggling Auto Quit on resumes handling.

NoBadge real-device checks must confirm that Do Not Disturb hides the WeChat Dock badge, Focus off restores the previous state, disabling the module does not strand hidden state, relaunch recovers pending state, unrelated badges remain unchanged, and missing Full Disk Access does not break the other modules.

Migration failure restores the legacy component that failed. Never intentionally leave old and new implementations handling the same behavior simultaneously.

## Phase 3 — v1.0 release

After Phase 2 passes:

1. freeze v1.0 source and docs;
2. run full verification;
3. package `Mica.app`;
4. produce SHA-256;
5. select/add the public repository license if still pending;
6. tag `v1.0.0`;
7. publish GitHub Release **Mica for macOS v1.0.0**;
8. update Local Compute with only the final Mac mini deployment facts;
9. update Local Compute with the retired legacy deployment and final recovery facts.

## After v1.0

Mica is allowed to grow by adding small first-party modules, but each new module must:

- solve a real macOS interaction problem;
- be maintained in this repository;
- naturally share the login-session background lifecycle;
- expose its own enable/disable toggle;
- keep its state and failure path separate from other modules;
- fit the AppKit / Accessibility / event-tap model or have a similarly lightweight local implementation;
- materially reduce deployment, permission or maintenance overhead by living in Mica.

Add modules explicitly in source. Do not prebuild a general plugin framework for hypothetical features.
