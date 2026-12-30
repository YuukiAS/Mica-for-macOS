#!/bin/bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$repo"

# An explicit build root must already exist. Never create a missing mount point.
verify_package() {
    local name="$1" package="$2" root
    local -a args=(--package-path "$package" --jobs 1 --no-parallel -Xswiftc -j1 --disable-automatic-resolution)
    if [ "${MICA_BUILD_ROOT+x}" = x ]; then
        if [[ "$(sysctl -n kern.memorystatus_vm_pressure_level)" != 1 ]]; then
            echo "Memory pressure warning. Pausing before $name." >&2
            return 75
        fi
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
bash scripts/check-boundary.sh
if [[ -d Mica.xcodeproj ]]; then
    python3 scripts/check-native.py
    bash -n scripts/build-candidate.sh
    bash -n scripts/check-package.sh
    bash -n scripts/verify-app.sh
fi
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

if forbidden_match -n --hidden --glob '!.git/**' --glob '!**/.build/**' \
    'BEGIN (RSA|OPENSSH|EC) PRIVATE KEY|AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{20,}|client_secret[[:space:]]*=' .; then
    printf 'Potential secret found.\n' >&2
    exit 1
fi

bash -n scripts/verify-core.sh
bash -n scripts/check-boundary.sh
printf 'Mica offline library verification passed.\n'
