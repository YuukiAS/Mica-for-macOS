# Mica for macOS

A lightweight native macOS helper for small, focused quality-of-life fixes.

Mica for macOS is intentionally narrow: one background app, one user LaunchAgent, one permission identity, and a small number of independent modules.

## v1.0 scope

Mica for macOS starts with two modules:

- **Ctrl Wheel** — use `Control + mouse wheel` to zoom in Microsoft Edge and Adobe Acrobat Pro while preserving normal scrolling everywhere else.
- **Auto Quit** — quit Preview and Markdown Preview after their last real window is closed, with a short recheck to avoid false exits.

The app is planned as a background `LSUIElement` app with no menu bar UI or settings window.

## Product identity

- Product: **Mica for macOS**
- App display name: **Mica**
- App bundle: `Mica.app`
- Bundle identifier: `org.yuukias.mica.macos`
- LaunchAgent label: `org.yuukias.mica.macos`
- Planned user install path: `~/Applications/Mica.app`

## Repository ownership

This repository is the canonical source for Mica for macOS source code, tests, build/install/update/uninstall logic, documentation, tags, and releases.

`YuukiAS/Local_Compute_Infrastructure` only records machine-specific deployment facts such as the installed version, permissions, login startup state, validation results, and recovery notes.

The existing Ctrl Wheel implementation remains temporarily in Local Compute only as the currently deployed migration source until Mica passes real-device regression testing.

## Status

Repository bootstrap is in progress. The current implementation plan is in [ROADMAP.md](ROADMAP.md).

No Mica build has been deployed yet. The existing Ctrl Wheel deployment remains unchanged until the controlled migration phase.
