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
    if printf '%s\n' "$2" | clean "$1" - >/dev/null; then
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
