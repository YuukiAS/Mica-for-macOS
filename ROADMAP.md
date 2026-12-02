# Mica for macOS ROADMAP

## Current decision

Mica for macOS is the standalone product owner for the small native macOS helpers previously planned or implemented inside `YuukiAS/Local_Compute_Infrastructure`.

v1.0 has exactly two modules:

- **Ctrl Wheel** — migrate the already validated Edge / Acrobat `Control + wheel` behavior.
- **Auto Quit** — implement last-window auto-quit for Preview and Markdown Preview.

No third module is planned for v1.0.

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
- Ctrl Wheel and Auto Quit modules;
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

Do not use migration as an excuse to redesign this policy.

### Auto Quit

Initial targets:

- Preview: `com.apple.Preview`
- Markdown Preview: `doc.md-preview`

Required semantics:

1. A target PID must first be observed with at least one real window before it becomes armed.
2. Minimizing, hiding, changing Spaces, or losing focus must not cause a quit.
3. When the last real window disappears, wait about 600 ms.
4. Recheck the same PID.
5. If it still runs and still has zero real windows, request normal termination with `NSRunningApplication.terminate()`.
6. If a window returns during the delay, cancel the pending quit.
7. Clear state when the process exits or its PID changes.

Do not use `kill`, `killall`, `kill -9`, or patch the target applications.

## Technical shape

v1.0 should remain:

`one LSUIElement app + one user LaunchAgent + one fixed TCC identity + two internal modules + one logging/install/release path`

Ctrl Wheel and Auto Quit share the AppKit / CFRunLoop process but maintain separate state.

Auto Quit window work must not block the Ctrl Wheel event callback.

No menu bar UI, settings window, plugin framework, dynamic modules, generic automation engine, or unrelated machine-management code.

## Explicitly out of scope

- UU Remote / UU session / UUFlow / snug;
- Karabiner-Elements;
- BetterDisplay;
- AltTab;
- Sleight;
- IINA / qView / MacPacker / iTerm2;
- ClickMate / NoBadge;
- ncmdump and other on-demand CLIs;
- Edge update governance;
- local AI / agent services;
- Finder/network/storage/system-settings governance.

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
3. confirm old Ctrl Wheel remains only as a temporary migration source and current deployed implementation;
4. do not move or stop the deployed Ctrl Wheel yet;
5. defer license selection until before the first public release unless the user chooses it earlier.

Phase 0 is complete when Local Compute no longer acts as a second planning/source tree for Mica.

## Phase 1 — unified offline candidate

Goal: create a buildable, testable Mica candidate without changing the Mac mini deployment.

Work:

1. migrate the existing Ctrl Wheel source/tests and necessary packaging logic into this repository;
2. establish the smallest Mica app/run loop;
3. attach Ctrl Wheel as the first internal module with behavior preserved;
4. implement Auto Quit directly as the second module;
5. keep Auto Quit policy testable without real apps;
6. create one `Info.plist`, one LaunchAgent, one install/update/uninstall path and one `verify.sh`;
7. use `Mica.app` and `org.yuukias.mica.macos`;
8. run only offline verification.

Acceptance:

- original Ctrl Wheel policy tests pass;
- Auto Quit tests cover initial zero-window state, arming, multi-window state, minimized windows, delayed cancel, confirmed quit, duplicate zero events, process exit and PID replacement;
- app bundle builds;
- ad-hoc signature, bundle identifier and plist validation pass;
- installer/update/uninstaller logic passes offline checks;
- existing deployed Ctrl Wheel remains untouched.

## Phase 2 — controlled Mac mini migration

Goal: replace the deployed Ctrl Wheel with Mica once, then validate both modules.

Sequence:

1. build and verify the Phase 1 candidate;
2. install `~/Applications/Mica.app`;
3. stop the old Ctrl Wheel LaunchAgent;
4. start Mica;
5. if macOS requires it, user authorizes the fixed Mica app for Accessibility;
6. regress Ctrl Wheel first;
7. validate Auto Quit second;
8. retire the old Ctrl Wheel only after both pass.

Ctrl Wheel real-device checks:

- Edge zoom in/out;
- Acrobat zoom in/out;
- ordinary wheel behavior;
- immediate ordinary scrolling after Control release;
- no change in non-target apps.

Auto Quit real-device checks:

- Preview and Markdown Preview remain running while a real window exists;
- minimizing the last window does not quit;
- closing one of multiple windows does not quit;
- closing the last real window triggers normal termination after the recheck;
- recreating a window during the delay cancels termination;
- relaunch attaches correctly;
- non-target apps are unchanged.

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

Add another module only after a real need appears and only when it:

- fixes a small macOS interaction problem;
- is maintained by us;
- naturally shares the login-session background lifecycle;
- fits the AppKit / Accessibility / event-tap model;
- materially reduces deployment, permission, or maintenance overhead by living in Mica.

Do not prebuild framework for hypothetical modules.
