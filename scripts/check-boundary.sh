#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v rg >/dev/null || exit 2

# Return 1 for a policy violation and propagate scanner failures.
clean() {
    local rc
    if rg -n --hidden --no-ignore "$@"; then return 1; else rc=$?; fi
    [ "$rc" -eq 1 ] || exit "$rc"
}
platform='(import[[:space:]]+((class|struct|func|enum)[[:space:]]+)?(AppKit|Cocoa|ApplicationServices|Carbon|CoreGraphics|ScreenCaptureKit|FinderSync|ServiceManagement|NoBadgeCore|MicaBackend)\b|AXIsProcessTrusted|CG(Event|RequestScreenCaptureAccess)|SMAppService|NS(Workspace|Pasteboard|RunningApplication)|x-apple\.systempreferences)'
ui='import[[:space:]]+SwiftUI|:[[:space:]]*View[[:space:]]*\{|\b(NS(Window|View|Panel|Menu|StatusItem|OpenPanel|Alert|ApplicationMain)|SwiftUI|NSHostingController)\b|@main\b|\b(launchctl|tccutil)\b'
clean "$platform" Sources/MicaCore Tests/MicaCoreTests
clean "$ui" Sources Tests
clean 'executable(Target)?[[:space:]]*\(|\.plugin[[:space:]]*\(' Package.swift
clean 'MicaBackend\.production\(|\b(AXIsProcessTrusted|CGEvent|SMAppService|NSWorkspace|NSPasteboard|MacSetup|CGRequestScreenCaptureAccess)\b' Tests
expect_rejected() {
    local rc=0
    printf '%s\n' "$2" | rg -n "$1" - >/dev/null || rc=$?
    if [ "$rc" -ne 0 ]; then
        printf 'Scanner accepted forbidden code\n' >&2
        exit 1
    fi
}
expect_rejected "$platform" '@preconcurrency import AppKit'
expect_rejected "$platform" 'let trusted = AXIsProcessTrusted()'
expect_rejected "$ui" 'import SwiftUI'
expect_rejected "$ui" 'class Settings: NSWindow {}'
printf 'import AppKit\nlet enabled = AXIsProcessTrusted()\n' | clean "$ui" -
printf 'import Foundation\n' | clean "$platform" -

# Only the two native targets may declare UI or a native entry point.
for dir in App Finder Shared; do
    if [ -d "$dir" ]; then
        clean '\b(launchctl|tccutil|killall|Process|NSTask)\b' "$dir" -g '*.swift'
    fi
done
for dir in Finder Shared; do
    if [ -d "$dir" ]; then
        clean 'import (MicaBackend|ServiceManagement|ScreenCaptureKit)|NSApplication\.shared|NSWorkspace\.shared\.open' "$dir" -g '*.swift'
    fi
done

allowed_path() {
    case "$1" in
        Mica.xcodeproj|Mica.xcodeproj/project.pbxproj|Mica.xcodeproj/xcshareddata/xcschemes/Mica.xcscheme|\
        App/Mica.entitlements|Finder/MicaFinder.entitlements|Finder/FinderSync.swift|\
        App/Info.plist|Finder/Info.plist|App/org.yuukias.mica.macos.plist) return 0 ;;
        Mica.xcodeproj/project.xcworkspace|Package.swift|Sources/*.swift|Tests/*.swift|legacy/*.swift|App/*.swift|Shared/*.swift) return 0 ;;
        *.swift|*.xcodeproj|*/project.pbxproj|project.pbxproj|*.entitlements|*.xcscheme|*.xcworkspace|*.xcconfig|\
        *.app|*.appex|*.dmg|*.pkg|*.xcarchive|*.xcresult|*.mobileprovision|*.provisionprofile|*.p12|\
        *FinderExtension*|*FinderSync*|*.plist|*/install.sh|*/uninstall.sh|*/deploy.sh|install.sh|uninstall.sh|deploy.sh) return 1 ;;
    esac
    return 0
}
allowed_path Mica.xcodeproj/project.pbxproj
allowed_path App/Mica.entitlements
for target in rogue/project.pbxproj App/Other.entitlements Other.app Finder/Other.appex rogue/main.swift install.sh; do
    if allowed_path "$target"; then exit 1; fi
done
paths="$(find . -path './.git' -prune -o -path '*/.build' -prune -o -path './legacy/ctrl-wheel' -prune -o -print)"
while IFS= read -r path; do
    if ! allowed_path "${path#./}"; then
        printf 'Unexpected product or deployment file: %s\n' "$path" >&2
        exit 1
    fi
done <<<"$paths"
