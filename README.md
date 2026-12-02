# Mica for macOS

A lightweight native macOS helper for small, focused quality-of-life fixes.

Mica for macOS uses one background app and one permission identity while keeping each feature independently switchable.

## v1.0 scope

Mica for macOS starts with three modules:

- **Ctrl Wheel** — use `Control + mouse wheel` to zoom in Microsoft Edge and Adobe Acrobat Pro while preserving normal scrolling everywhere else.
- **Auto Quit** — automatically quit user-selected macOS apps after their last real window is closed, with a short recheck to avoid false exits.
- **NoBadge** — follow selected Focus modes and hide/restore selected Dock notification badges, based on the validated NoBadge implementation.

Each module has its own toggle.

Auto Quit maintains an editable application list. Initial candidates are Preview, Markdown Preview and IINA; applications can be added or removed later without changing the source code.

## Settings

Mica runs quietly in the background when started at login.

Opening `Mica.app` manually shows a minimal settings window where the user can:

- enable or disable Ctrl Wheel;
- enable or disable Auto Quit;
- add or remove Auto Quit applications;
- enable or disable NoBadge;
- configure NoBadge's managed apps and selected Focus modes.

The settings model is intentionally simple and is not a plugin system.

## Permissions

Ctrl Wheel / Auto Quit may use Accessibility/device-control permission. NoBadge requires Full Disk Access for its private Focus and notification-preference access. Mica should keep unaffected modules usable when another module lacks permission.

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

The validated legacy Ctrl Wheel product implementation is preserved in [`legacy/ctrl-wheel/`](legacy/ctrl-wheel/) as the Phase 1 behavior-migration and regression baseline. The validated NoBadge source remains in `YuukiAS/NoBadge` until its migration baseline is imported during Phase 1. Local Compute retains machine-specific deployment facts.

## Status

Phase 0 is complete. No Mica build has been deployed yet, and the existing Ctrl Wheel deployment remains unchanged. Phase 1 will build the unified Mica app with Ctrl Wheel, configurable Auto Quit and NoBadge as the initial three modules. Auto Quit and the Mica NoBadge module have not been implemented. See [ROADMAP.md](ROADMAP.md) for the controlled migration plan.
