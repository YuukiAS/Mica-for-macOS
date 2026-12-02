# NoBadgeCore migration source

- Source repository: `YuukiAS/NoBadge`
- Exact source commit: `795f37f02bb6b05f4813bc0e86e3616f3a093ff1`
- Validated release: `v0.1.48-yuukias.1`
- Mac mini baseline: WeChat (`com.tencent.xinWeChat`) follows Do Not Disturb.
- Imported scope: the complete `Packages/NoBadgeCore` Swift package, original tests, the required `NoBadge/Resources/Compatibility.json` fixture, the non-invoked Lab source, plus the repository MIT license.
- Original package files, fixture, and `LICENSE` are byte-preserved. The repository-root fixture mirror preserves the unchanged upstream test's original relative lookup. Verify the baseline with `shasum -a 256 -c SOURCE_MANIFEST.sha256`, and verify the mirror with `cmp NoBadge/Resources/Compatibility.json ../../NoBadge/Resources/Compatibility.json` from this directory.
- `swift test --package-path legacy/nobadge-core` runs only the package tests; do not run `NoBadgeLab` or real Focus/notification-database experiments during this phase.
