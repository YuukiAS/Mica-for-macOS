# Mica for macOS ROADMAP

## Current decision

Mica for macOS is the standalone product owner for the small native macOS helpers previously planned or implemented inside `YuukiAS/Local_Compute_Infrastructure`.

v1.0 starts with two modules:

- **Ctrl Wheel** — migrate the already validated Edge / Acrobat `Control + wheel` behavior.
- **Auto Quit** — automatically quit user-selected macOS apps after their last real window is closed.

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

The old Ctrl Wheel implementation in Local Compute remains temporarily as the currently deployed migration source until Mica passes real-device regression. New Mica product development happens here.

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
- future modules: the same pattern.

Turning a module off should stop that module's observers/event handling without requiring a logout or separate daemon. Turning it on should activate the module in the existing Mica process.

Preferences should use Mica's own persistent user settings, such as `UserDefaults` under the Mica bundle identity. Machine-specific repositories must not become the source of truth for ordinary Mica feature preferences.

This settings model is intentionally small. Do not build a generic plugin manager, module marketplace, scripting UI or dynamic loader.

## v1.0 behavior

### Ctrl Wheel

Source of migration behavior:

`YuukiAS/Local_Compute_Infrastructure/macos/ctrl-wheel/`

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

## Technical shape

v1.0 should remain:

`one LSUIElement app + one user LaunchAgent + one fixed TCC identity + independent internal modules + one minimal settings window + one logging/install/release path`

Ctrl Wheel and Auto Quit share the AppKit / CFRunLoop process but maintain separate state.

Auto Quit window work must not block the Ctrl Wheel event callback.

The app may use a small internal module registry or explicit module list so settings toggles can start/stop modules consistently. Keep this compile-time and simple; do not create a plugin framework or dynamic loading system.

## Explicitly out of scope

- UU Remote / UU session / UUFlow / snug;
- Karabiner-Elements;
- BetterDisplay;
- AltTab;
- Sleight;
- qView / MacPacker / iTerm2 and other unrelated third-party apps;
- ClickMate / NoBadge;
- ncmdump and other on-demand CLIs;
- Edge update governance;
- local AI / agent services;
- Finder/network/storage/system-settings governance;
- plugin framework;
- dynamic modules;
- generic automation engine.

Third-party apps such as Preview, Markdown Preview and IINA may be Auto Quit targets; their source or configuration does not become part of Mica.

## Phase 0 — repository split and ownership freeze

Status: **IN PROGRESS**

Already completed:

- public repository `YuukiAS/Mica-for-macOS` created;
- product name and product identity selected;
- repository README / AGENTS / ROADMAP bootstrap created;
- future Auto Quit development redirected here.

Remaining:

1. register `YuukiAS/Mica-for-macOS` as the external product owner in Local Compute;
2. remove the duplicate transitional Auto Quit/Mica ROADMAP from Local Compute;
3. migrate the validated Ctrl Wheel source into this repository as the migration baseline;
4. confirm old Ctrl Wheel remains only as a temporary migration source and current deployed implementation;
5. do not move or stop the deployed Ctrl Wheel yet;
6. defer license selection until before the first public release unless the user chooses it earlier.

Phase 0 is complete when Local Compute no longer acts as a second planning/source tree for Mica.

## Phase 1 — unified offline candidate

Goal: create a buildable, testable Mica candidate without changing the Mac mini deployment.

Work:

1. migrate the existing Ctrl Wheel source/tests and necessary packaging logic into this repository;
2. establish the smallest Mica app/run loop;
3. add a minimal settings window that appears on manual app open but not login-background launch;
4. implement persistent per-module toggles;
5. attach Ctrl Wheel as the first internal module with behavior preserved;
6. implement Auto Quit as the second module;
7. implement the editable Auto Quit application allowlist;
8. seed/validate the initial candidates Preview, Markdown Preview and IINA;
9. keep Auto Quit policy testable without real apps;
10. create one `Info.plist`, one LaunchAgent, one install/update/uninstall path and one `verify.sh`;
11. use `Mica.app` and `org.yuukias.mica.macos`;
12. run only offline verification.

Acceptance:

- original Ctrl Wheel policy tests pass;
- disabling Ctrl Wheel prevents its event transformation path;
- Auto Quit tests cover initial zero-window state, arming, multi-window state, minimized windows, delayed cancel, confirmed quit, duplicate zero events, process exit and PID replacement;
- Auto Quit allowlist tests cover add, remove, persistence and identity by bundle ID;
- disabling Auto Quit stops monitoring while preserving the configured allowlist;
- manual-open versus background-launch behavior is testable;
- app bundle builds;
- ad-hoc signature, bundle identifier and plist validation pass;
- installer/update/uninstaller logic passes offline checks;
- existing deployed Ctrl Wheel remains untouched.

## Phase 2 — controlled Mac mini migration

Goal: replace the deployed Ctrl Wheel with Mica once, then validate both modules and settings behavior.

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
10. retire the old Ctrl Wheel only after all checks pass.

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

Migration failure restores the old Ctrl Wheel first. Never leave both helpers intentionally active.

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
9. remove the obsolete Ctrl Wheel source copy from Local Compute once rollback no longer depends on it.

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
