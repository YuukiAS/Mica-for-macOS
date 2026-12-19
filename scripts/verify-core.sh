#!/bin/bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$repo"

# An explicit build root must already exist. Never create a missing mount point.
verify_package() {
    local name="$1" package="$2" root
    local -a args=(--package-path "$package" --jobs 1)
    if [ "${MICA_BUILD_ROOT+x}" = x ]; then
        case "$MICA_BUILD_ROOT" in
            /*) ;;
            *) printf 'MICA_BUILD_ROOT must be an absolute directory.\n' >&2; return 1 ;;
        esac
        root="$(cd "$MICA_BUILD_ROOT" && pwd -P)" || return 1
        if [ "$root" = / ] || [ ! -w "$root" ]; then
            printf 'Invalid or unwritable MICA_BUILD_ROOT.\n' >&2
            return 1
        fi
        args+=(--scratch-path "$root/swift/$name" --cache-path "$root/swift/cache")
    fi
    swift test "${args[@]}"
}

command -v rg >/dev/null || { printf 'Missing ripgrep.\n' >&2; exit 1; }
verify_package mica .
verify_package nobadge legacy/nobadge-core
verify_package clickmate legacy/clickmate-core

(
    cd legacy/nobadge-core
    shasum -a 256 -c SOURCE_MANIFEST.sha256
    cmp NoBadge/Resources/Compatibility.json ../../NoBadge/Resources/Compatibility.json
)
(
    cd legacy/clickmate-core
    shasum -a 256 -c SOURCE_MANIFEST.sha256
)

for required in \
    Package.swift \
    docs/CORE_CONTRACT.md \
    legacy/nobadge-core/MIGRATION_SOURCE.md \
    legacy/nobadge-core/LICENSE \
    legacy/clickmate-core/MIGRATION_SOURCE.md \
    legacy/clickmate-core/LICENSE
do
    [ -f "$required" ] || { printf 'Missing required core artifact: %s\n' "$required" >&2; exit 1; }
done

forbidden_artifacts="$(find "$repo" \
    -path "$repo/.git" -prune -o \
    -path '*/.build' -prune -o \
    -path "$repo/legacy/ctrl-wheel" -prune -o \
    \( -name '*.xcodeproj' -o -name project.pbxproj -o -name '*.entitlements' \
       -o -name '*.app' -o -name '*FinderExtension*' -o -name '*FinderSync*' \
       -o -name install.sh -o -name uninstall.sh -o -name deploy.sh \) -print)"
[ -z "$forbidden_artifacts" ] || {
    printf 'Forbidden pre-UI artifact found:\n%s\n' "$forbidden_artifacts" >&2
    exit 1
}

# rg returns 1 only for a clean scan. Propagate missing inputs and I/O errors.
forbidden_match() {
    local status
    if rg "$@"; then
        return 0
    else
        status=$?
        [ "$status" -eq 1 ] || exit "$status"
        return 1
    fi
}

if forbidden_match -n 'import SwiftUI|^[[:space:]]*import AppKit|:[[:space:]]*View[[:space:]]*\{' Sources Tests; then
    printf 'UI code is forbidden in the pre-UI core.\n' >&2
    exit 1
fi

if forbidden_match -n 'AXIsProcessTrusted|CGRequestScreenCaptureAccess|x-apple\.systempreferences|SMAppService|NSWorkspace[^\n]*open' Sources Tests; then
    printf 'Real permission, System Settings, or deployment integration is forbidden in the core.\n' >&2
    exit 1
fi

if forbidden_match -n --hidden --glob '!.git/**' --glob '!**/.build/**' \
    'BEGIN (RSA|OPENSSH|EC) PRIVATE KEY|AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{20,}|client_secret[[:space:]]*=' .; then
    printf 'Potential secret found.\n' >&2
    exit 1
fi

bash -n scripts/verify-core.sh
printf 'Mica pre-UI core verification passed.\n'
