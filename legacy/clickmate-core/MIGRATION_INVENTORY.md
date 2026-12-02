# ClickMate migration inventory

Included now:

- `QuickFeatureID`, `KeyboardShortcut`, `QuickFeatureSettings`, `ScreenshotSettings`;
- `FinderCutSession` and `FinderCutKeyEvents`, including the build-17 session-tap marker behavior and 350 ms copy wait;
- menu command tokens, path formatting, file-template validation, and temporary-directory-safe file creation;
- focused command-line tests and MIT attribution.

Deferred until the user approves the UI/Xcode phase:

- the full ClickMate preferences graph and settings import/export UI;
- `ClickMateFinderExtension/FinderSync.swift` and its extension target;
- Finder monitoring, bookmarks/App Group transport, helper/App targets, entitlements, permission flows, screenshot selection/annotation UI, and real Finder operations.

MicaCore owns the new stable preferences contract. Deferred source is imported only when its platform integration is ready to be connected and tested.
