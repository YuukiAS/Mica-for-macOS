#!/bin/bash
# Run only with the approved external build root and an active resource monitor.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
root="$(cd "$MICA_BUILD_ROOT" && pwd -P)"
temp="$(cd "$TMPDIR" && pwd -P)"
[[ "$root" == "$MICA_BUILD_ROOT" && "$root" != / && "$temp" == "$root/private/"* ]] || exit 2

ready() {
    [[ "$(sysctl -n kern.memorystatus_vm_pressure_level)" == 1 ]] || return 75
    [[ "$(df -k /System/Volumes/Data | awk 'END{print $4}')" -gt 29296875 ]] || return 75
    [[ "$(cd "$MICA_BUILD_ROOT" && pwd -P)" == "$root" && -w "$root" ]] || return 75
}
if [[ "$#" == 0 ]]; then
    ready
    bash scripts/verify-core.sh
    ready
    bash scripts/build-candidate.sh Release unsigned
    ready
    bash scripts/build-candidate.sh Isolation unsigned
elif [[ "$1" != --review && ( "$#" != 1 || "$1" != --inspect-only ) ]]; then
    exit 2
fi
products="$root/xcode/DerivedData/Build/Products"
exe="$products/Debug/Mica.app/Contents/MacOS/Mica"
# A normal Debug or Release target must never be opened by this script.
LC_ALL=C grep -aFq MICA_TEST_ROOT "$exe"
LC_ALL=C grep -aFq 'ISOLATED_START mode=' "$exe"
if LC_ALL=C grep -aFq MICA_TEST_ROOT "$products/Release/Mica.app/Contents/MacOS/Mica"; then
    exit 3
else
    [[ "$?" == 1 ]] || exit 4
fi
out="$(mktemp -d "$temp/inspection.XXXXXXXX")"
echo "Isolated window run $out"
mkdir "$out"/{lifecycle,workflow,matrix}
inspect() {
    ready
    local path="$out/$1"
    local mode="$2"
    shift 2
    MICA_TEST_ROOT="$path" MICA_INSPECT="$mode" "$exe" "$@"
}
if [[ "${1:-}" == --review ]]; then
    shift
    mkdir "$out/review"
    inspect review review "$@"
    exit
fi
inspect lifecycle cold
inspect lifecycle cold --background
mkdir "$out/recovery"
printf '{' >"$out/recovery/prefs.json"
inspect recovery recovery
inspect workflow workflow
inspect matrix matrix
python3 - "$out" <<'PY'
import itertools
import json
from pathlib import Path
import sys
root = Path(sys.argv[1])
ids = [f'{i:03}' for i in range(1, 19)] + ['001A', '015R', '015A', '014A']
for scene, width, mode in itertools.product(ids, (700,820,1024), ('light','dark')):
    name = root / 'matrix' / f'MM-{scene}-{width}-{mode}'
    data = json.loads(name.with_suffix('.json').read_text())
    if not data['tree'] or data['id'] != name.name or data['pixels'] != [width * data['scale'],600 * data['scale']]:
        raise SystemExit('Invalid window evidence: ' + name.name)
    if name.with_suffix('.png').stat().st_size < 1024:
        raise SystemExit('Missing image: ' + name.name)
print('132 window records collected. Visual review required.')
PY
