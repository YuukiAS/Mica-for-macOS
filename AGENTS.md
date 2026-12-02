# AGENTS.md

## Scope

This repository is the sole product source of truth for **Mica for macOS**.

Mica is a small native macOS background helper. Keep it narrow, auditable, and easy to remove.

v1.0 contains only:

- Ctrl Wheel;
- Auto Quit.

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

`one LSUIElement app + one user LaunchAgent + one fixed TCC identity + one logging/install/release path`

Keep Ctrl Wheel and Auto Quit state separate. A slow Auto Quit window check must never block the Ctrl Wheel event callback.

Do not introduce:

- plugin systems;
- dynamic module loading;
- menu bar UI;
- settings windows;
- a general automation framework;
- a shell-script host;
- subprocess isolation unless a real fault requires it;
- Xcode project or Swift Package solely for abstraction if direct `swiftc` remains sufficient.

## Ctrl Wheel migration rule

The deployed Ctrl Wheel in `YuukiAS/Local_Compute_Infrastructure/macos/ctrl-wheel/` is an already validated implementation.

During migration:

- preserve its behavior before refactoring;
- preserve application-specific thresholds, cooldowns, gesture segmentation, inertia filtering, foreground/control-state rechecks, and ordinary-scroll passthrough;
- keep the existing deployed Ctrl Wheel running until Mica has passed real-device regression testing;
- do not change the old installation during offline implementation phases.

## Auto Quit rule

Initial targets are fixed:

- Preview: `com.apple.Preview`
- Markdown Preview: `doc.md-preview`

A target process must first be observed with at least one real window before becoming armed.

After the last real window disappears, wait about 600 ms and recheck the same process. Quit only if it is still running and still has zero real windows.

Minimizing, hiding, changing Spaces, or losing focus must not trigger a quit.

Use normal application termination semantics. Do not use `kill`, `killall`, or modify target application binaries.

## Permissions

Use the minimum macOS permissions needed for the implemented behavior.

Do not proactively open System Settings or trigger permission prompts during offline verification.

Tests and `verify.sh` must not alter TCC state or terminate real user applications.

## Repository boundaries

This repository owns:

- source code;
- tests;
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
- NoBadge;
- Edge update governance;
- local AI/agent services;
- storage/network/Finder/system-settings governance.

## Safety and verification

Do not install or replace the deployed helper during an offline implementation phase.

Before any real migration:

1. build and verify the candidate;
2. retain a working rollback path to the old Ctrl Wheel;
3. perform Ctrl Wheel regression first;
4. perform Auto Quit regression second;
5. retire the old Ctrl Wheel only after both pass.

Keep logs low-volume and operational. Never log document titles, user text, window contents, credentials, or raw input events.
