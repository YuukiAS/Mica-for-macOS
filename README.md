# Mica for macOS

A lightweight native macOS helper for small, focused quality-of-life fixes.

Mica for macOS uses one background app and one permission identity while keeping each feature independently switchable.

## v1.0 scope

Mica for macOS starts with two modules:

- **Ctrl Wheel** — use `Control + mouse wheel` to zoom in Microsoft Edge and Adobe Acrobat Pro while preserving normal scrolling everywhere else.
- **Auto Quit** — automatically quit user-selected macOS apps after their last real window is closed, with a short recheck to avoid false exits.

Each module has its own toggle.

Auto Quit maintains an editable application list. Initial candidates are Preview, Markdown Preview and IINA; applications can be added or removed later without changing the source code.

## Settings

Mica runs quietly in the background when started at login.

Opening `Mica.app` manually shows a minimal settings window where the user can:

- enable or disable Ctrl Wheel;
- enable or disable Auto Quit;
- add or remove Auto Quit applications.

The settings model is intentionally simple and is not a plugin system.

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

The validated legacy Ctrl Wheel product implementation is preserved in [`legacy/ctrl-wheel/`](legacy/ctrl-wheel/) as the Phase 1 behavior-migration and regression baseline. Local Compute retains only machine-specific facts about the still-running legacy deployment.

## Status

Phase 0 is complete. No Mica build has been deployed yet, and the existing Ctrl Wheel deployment remains unchanged. Phase 1 will use the preserved legacy baseline to build the unified Mica app. Auto Quit has not been implemented. See [ROADMAP.md](ROADMAP.md) for the controlled migration plan.
