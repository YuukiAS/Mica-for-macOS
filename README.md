# Mica for macOS

A lightweight native macOS helper for small, focused quality-of-life fixes.

Mica for macOS uses one background app and one permission identity while keeping each feature independently switchable.

## v1.0 scope

Mica for macOS starts with four modules:

- **Ctrl Wheel** — use `Control + mouse wheel` to zoom in Microsoft Edge and Adobe Acrobat Pro while preserving normal scrolling everywhere else.
- **Auto Quit** — automatically quit user-selected macOS apps after their last real window is closed, with a short recheck to avoid false exits.
- **NoBadge** — follow selected Focus modes and hide/restore selected Dock notification badges, based on the validated NoBadge implementation.
- **ClickMate** — Finder context-menu tools, file utilities, Finder Cut and optional screenshot features migrated from the validated ClickMate build.

Each module has its own toggle.

Auto Quit maintains an editable application list. The list starts empty. Preview, Markdown Preview and IINA are migration candidates. Users can add or remove apps at any time.

## Settings

Mica runs quietly in the background when started at login.

Opening `Mica.app` manually shows a minimal settings window where the user can:

- enable or disable Ctrl Wheel;
- enable or disable Auto Quit;
- add or remove Auto Quit applications;
- enable or disable NoBadge;
- configure NoBadge's managed apps and selected Focus modes;
- enable or disable ClickMate;
- configure ClickMate Finder Tools, Finder Cut and optional Screenshots independently.

The settings model is intentionally simple and is not a plugin system.

## Permissions

Mica requests permission only after the user enables the feature that needs it. Ctrl Wheel / Auto Quit may use Accessibility; NoBadge uses Full Disk Access; ClickMate Finder Tools use the Finder extension and selected-folder access; Finder Cut uses Accessibility; Screenshots use Screen Recording. Missing setup affects only the relevant feature.

## Product identity

- Product: **Mica for macOS**
- App display name: **Mica**
- App bundle: `Mica.app`
- Bundle identifier: `org.yuukias.mica.macos`
- LaunchAgent label: `org.yuukias.mica.macos`
- Planned user install path: `~/Applications/Mica.app`

## Repository ownership

This repository is the canonical source for Mica for macOS source code, tests, settings UI, build/install/update/uninstall logic, documentation, tags, and releases.

`YuukiAS/Local_Compute_Infrastructure` only records machine-specific deployment facts such as the installed version, permissions, login startup state, validation results, and recovery notes.

The validated legacy Ctrl Wheel implementation is preserved in [`legacy/ctrl-wheel/`](legacy/ctrl-wheel/). NoBadge migrates from `YuukiAS/NoBadge` validated commit `795f37f02bb6b05f4813bc0e86e3616f3a093ff1`. ClickMate migrates from `YuukiAS/ClickMate` validated build 1.3.7 build 17 at commit `ad73e61570b4a2302a8207246b172fdbc958d038`. Existing standalone deployments remain unchanged until their Mica replacements pass regression.

## Status

Phase 1A0 — Pre-UI Core Foundation is complete. The repository now has a command-line-tested Swift package for four-module state/readiness, versioned preferences, the migrated Ctrl Wheel policy, the complete Auto Quit state machine, NoBadge and ClickMate frozen core baselines, and the stable [Core Contract](docs/CORE_CONTRACT.md).

The Swift 6 [backend library](docs/BACKEND_ACCEPTANCE.md) adds a single settings and runtime entry point with macOS adapters. See the [ClickMate source map](docs/BUILD17.md) and [offline verification commands](docs/BACKEND_ACCEPTANCE.md#复验).

Phase 1A adds the shared Mica scheme, a native settings window and an embedded Finder Sync target. The [candidate guide](docs/APP_ACCEPTANCE.md) lists build commands, test scope and outstanding checks. Existing Ctrl Wheel, NoBadge and ClickMate installations stay in place until [live migration](ROADMAP.md#phase-2--controlled-mac-mini-migration).

## Planned desktop workflows

[TODO.md](TODO.md) tracks Gemini App → Notion App copy and paste with editable math, plus text and background colors for existing Notion equation blocks. Both are planned and await desktop validation. [Mica for Web](https://github.com/YuukiAS/Mica-for-Web) owns the browser features.
