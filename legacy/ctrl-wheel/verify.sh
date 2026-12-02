#!/bin/bash
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd -P)"
if [ "$#" -eq 1 ]; then
    stage="$1"
else
    [ "$#" -eq 0 ]
    stage="$(mktemp -d)"
    trap 'rm -rf "$stage"' EXIT
fi
/bin/bash -n "$src/install.sh"
/bin/bash -n "$src/uninstall.sh"
/bin/bash "$src/install.sh" --prepare "$stage"
/usr/bin/swiftc -parse-as-library -D TESTING -warnings-as-errors -module-cache-path "$stage/module-cache" \
    "$src/CtrlWheel.swift" "$src/CtrlWheelTests.swift" -o "$stage/tests"
"$stage/tests"
