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

The existing Ctrl Wheel implementation remains temporarily in Local Compute only as the currently deployed migration source until Mica passes real-device regression testing.

## Status

Repository bootstrap and migration are in progress. The implementation plan is in [ROADMAP.md](ROADMAP.md).

No Mica build has been deployed yet. The existing Ctrl Wheel deployment remains unchanged until the controlled migration phase.
