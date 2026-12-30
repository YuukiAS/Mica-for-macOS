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
elif [[ "$1" != --review ]]; then
    [[ "$#" == 1 ]] || exit 2
    case "$1" in
        --inspect-only|--navigation-only|--folders-only|--badges-only|--auto-quit-only|--wheel-only|--preferences-only|--writers-only|--screenshots-only|--moves-only|--archive-only|--archive-writers-only|--soak-only|--soak-smoke) ;;
        *) exit 2 ;;
    esac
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
    local home="$path/home"
    if [[ "$mode" == writers ]]; then home="$path/home-$1"; fi
    mkdir -p "$home"
    HOME="$home" CFFIXED_USER_HOME="$home" MICA_TEST_ROOT="$path" MICA_INSPECT="$mode" "$exe" "$@"
}
if [[ "${1:-}" == --review ]]; then
    shift
    mkdir "$out/review"
    inspect review review "$@"
    exit
fi
# The 31-minute run is deliberately separate from the build and matrix.
case "${1:-}" in
    --soak-only|--soak-smoke)
        inspect soak soak "${1}" | tee "$out/soak.log"
        grep -q '^soak completed ' "$out/soak.log"
        inspect soak soak --background
        exit
        ;;
esac
case "${1:-}" in
    ""|--inspect-only|--archive-writers-only)
        for phase in owner delayed early moved replaced inplace occupied; do
            pair="archive-$phase"
            dir="$out/$pair/Volumes/Work"
            role="$phase"
            if [[ "$phase" == owner || "$phase" == delayed ]]; then
                role=owner
                dir="$out/$pair/Volumes/peer/Volumes/Work"
            fi
            inspect "$pair" archive "$role" >"$out/$pair.log" 2>&1 &
            owner=$!
            status=0
            for ((i=0; i<150; i++)); do
                [[ ! -e "$dir/ready" ]] || break
                kill -0 "$owner" 2>/dev/null || break
                sleep 0.1
            done
            if [[ ! -e "$dir/ready" ]]; then
                status=1
            elif [[ "$role" == owner ]]; then
                peer=peer
                if [[ "$phase" == delayed ]]; then peer=delayed; fi
                inspect "$pair/Volumes/peer" archive "$peer" || status=$?
            else
                python3 -I - "$phase" "$dir" <<'PY' || status=$?
from pathlib import Path
from zipfile import ZipFile
import sys
phase, root = sys.argv[1], Path(sys.argv[2])
source = root / "Report.zip"
if phase == "moved":
    source.rename(root / "moved.zip")
else:
    initial = source.stat()
    target = {"inplace": source, "early": root / "new.zip",
              "replaced": root / "new.zip", "occupied": root / "Report.zip.bak"}[phase]
    with ZipFile(target, "w" if phase == "inplace" else "x") as archive:
        archive.writestr("Report/Notes.md", phase)
        archive.writestr("Report/Kept.txt", "external")
    if phase == "inplace":
        # Keep both identity and length, leaving time metadata to detect the change.
        with ZipFile(target, "a") as archive:
            archive.comment = b" " * (initial.st_size - target.stat().st_size)
        after = source.stat()
        assert (after.st_ino, after.st_size) == (initial.st_ino, initial.st_size)
    if phase in ("replaced", "early"):
        target.replace(source)
(root / "resume").touch()
PY
            fi
            wait "$owner" || status=$?
            cat "$out/$pair.log"
            [[ "$status" == 0 ]] || exit "$status"
            python3 -I - "$phase" "$dir" <<'PY'
from pathlib import Path
from zipfile import ZipFile
import sys
phase, root = sys.argv[1], Path(sys.argv[2])
original = ("first version", "keep me")
saved = ("\n".join(f"local draft line {line}" for line in range(1, 33)), "keep me")
external = (phase, "external")
expected = {"Report.zip.bak": original}
if phase in ("owner", "delayed"):
    expected["Report.zip"] = saved
elif phase == "moved":
    expected["moved.zip"] = original
elif phase == "occupied":
    expected = {"Report.zip": original, "Report.zip.bak": external}
elif phase == "early":
    expected = {"Report.zip": external}
else:
    expected["Report.zip"] = external
actual = {}
for file in [*root.glob("*.zip"), *root.glob("*.bak")]:
    with ZipFile(file) as archive:
        actual[file.name] = (archive.read("Report/Notes.md").decode(), archive.read("Report/Kept.txt").decode())
assert actual == expected, (phase, actual)
assert not list(root.glob(".*.tmp")) and not list(root.glob("*.lock"))
print("archive writer verified", phase, sorted(actual))
PY
        done
        if [[ "${1:-}" == --archive-writers-only ]]; then exit; fi
        ;;
esac
case "${1:-}" in
    ""|--inspect-only|--archive-only)
        for width in 700 820; do
            inspect "archive-$width" archive "$width" | tee "$out/archive-$width.log"
            grep -q '^archive conflict .* binary scroll .* reopen$' "$out/archive-$width.log"
            python3 -I - "$out/archive-$width/Volumes/Work" <<'PY'
from pathlib import Path
import sys
import zipfile
root = Path(sys.argv[1])
def read_report(path):
    with zipfile.ZipFile(path) as report:
        assert report.read("Report/Kept.txt").decode() == "keep me"
        try:
            report.read("Report/Raw.bin").decode()
        except UnicodeDecodeError:
            pass
        else:
            raise SystemExit("Expected the non-text entry to remain unreadable as UTF-8")
        return report.read("Report/Notes.md").decode()
archive = root / "Report.zip"
assert read_report(archive) == "next revision"
backups = list(root.glob("Report.zip*.bak"))
assert len(backups) == 3 and read_report(root / "Report.zip.bak") == "first version"
assert {read_report(path) for path in backups if path.name != "Report.zip.bak"} == {
    "other writer", "confirmed revision"
}
assert (root / "Report/Notes.md").read_text() == "other writer"
assert not list(root.glob(".*.tmp")) and not list(root.glob(".clickmate-compress-*"))
print("archive verified final zip and three preserved versions")
PY
        done
        if [[ "${1:-}" == --archive-only ]]; then exit; fi
        ;;
esac
case "${1:-}" in
    ""|--inspect-only|--moves-only)
        inspect moves moves | tee "$out/moves.log"
        grep -q '^moves same source .* retry restored$' "$out/moves.log"
        if [[ "${1:-}" == --moves-only ]]; then exit; fi
        ;;
esac
case "${1:-}" in
    ""|--inspect-only|--screenshots-only)
        inspect screenshots screenshots | tee "$out/screenshots.log"
        grep -q '^screenshots copy-retry partial .* reuse$' "$out/screenshots.log"
        if [[ "${1:-}" == --screenshots-only ]]; then exit; fi
        ;;
esac
case "${1:-}" in
    ""|--inspect-only|--writers-only)
        for phase in commit interrupt; do
            pair="writers-$phase"
            mkdir "$out/$pair"
            printf '%s\n' '{"schemaVersion":1,"modules":{"autoQuit":true},"autoQuit":{"allowlist":["com.colliderli.iina"]}}' >"$out/$pair/prefs.json"
            inspect "$pair" writers owner "$phase" >"$out/$pair/owner.log" 2>&1 &
            owner=$!
            inspect "$pair" writers contender "$phase" >"$out/$pair/contender.log" 2>&1 &
            contender=$!
            status=0
            wait "$owner" || status=$?
            touch "$out/$pair/owner-exited"
            wait "$contender" || status=$?
            cat "$out/$pair/owner.log" "$out/$pair/contender.log"
            [[ "$status" == 0 ]] || exit "$status"
            grep -q "^writers $phase busy " "$out/$pair/contender.log"
        done
        if [[ "${1:-}" == --writers-only ]]; then exit; fi
        ;;
esac
case "${1:-}" in
    ""|--inspect-only|--preferences-only)
        for phase in edit reopen; do
            inspect preferences preferences "$phase" | tee "$out/preferences-$phase.log"
            grep -q "^preferences $phase " "$out/preferences-$phase.log"
        done
        if [[ "${1:-}" == --preferences-only ]]; then exit; fi
        ;;
esac
case "${1:-}" in
    ""|--inspect-only|--wheel-only)
        inspect ctrlWheel ctrlWheel | tee "$out/ctrl-wheel.log"
        grep -q '^ctrlWheel width=700 .* pairs=5$' "$out/ctrl-wheel.log"
        if [[ "${1:-}" == --wheel-only ]]; then exit; fi
        ;;
esac
case "${1:-}" in
    ""|--inspect-only|--auto-quit-only)
        inspect autoQuit autoQuit | tee "$out/auto-quit.log"
        grep -q '^autoQuit width=700 .* requests=3$' "$out/auto-quit.log"
        if [[ "${1:-}" == --auto-quit-only ]]; then exit; fi
        ;;
esac
case "${1:-}" in
    ""|--inspect-only|--badges-only)
        for phase in interrupt disable restore clean; do
            inspect badges badges "$phase" | tee "$out/badges-$phase.log"
            grep -q "^badges $phase " "$out/badges-$phase.log"
        done
        if [[ "${1:-}" == --badges-only ]]; then exit; fi
        ;;
esac
if [[ "${1:-}" != --navigation-only ]]; then
    inspect folders folders | tee "$out/folders.log"
    grep -q '^folders width=700 .* stale$' "$out/folders.log"
    if [[ "${1:-}" == --folders-only ]]; then exit; fi
fi
for width in 700 820 1024; do
    inspect "input-$width" navigation "$width" | tee "$out/input-$width.log"
    grep -q "^navigation width=$width .*localFocus=preserved$" "$out/input-$width.log"
    echo "Isolated Quit completed at width=$width"
done
if [[ "${1:-}" == --navigation-only ]]; then exit; fi
inspect failure-manual startupFailure
inspect failure-background startupFailure --background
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
copy = json.loads(Path("Shared/Copy.json").read_text())
# A container-only accessibility tree or the previous screen is not a pass.
scenes = {
    "001": ("overview", "diskHint", "partial"), "001A": ("overview", "scope", "on"),
    "002": ("badges", "managed"), "003": ("general", "login", "notRegistered"),
    "004": ("shortcuts", "conflict"), "005": ("wheel", "edge", "acrobat"),
    "006": ("autoQuit", "emptyApps"), "007": ("autoQuit", "watch"),
    "008": ("badges", "doNotDisturb"), "009": ("restorePage", "pendingRestore", "restore"),
    "010": ("click", "finderTools", "cut", "screenshots"), "011": ("choose", "multi"),
    "012": ("finderTools", "canCopy", "canCreate"), "013": ("finderTools", "readHint", "notWritable"),
    "014": ("finderTools", "offlineHint", "unavailable"), "014A": ("finderTools", "canCreate", "visible"),
    "015": ("finderTools", "renewHint", "renew"), "015R": ("finderTools", "renewHint", "renew"),
    "015A": ("finderTools", "visible", "canCreate"), "016": ("screenshots", "enableShot", "screenHint"),
    "017": ("access", "recordingReady"), "018": ("access", "lostAccess", "ax")
}
if set(scenes) != set(ids):
    raise SystemExit("Incomplete scene contract")
failures = []
for scene, width, mode in itertools.product(ids, (700,820,1024), ('light','dark')):
    name = root / 'matrix' / f'MM-{scene}-{width}-{mode}'
    data = json.loads(name.with_suffix('.json').read_text())
    tree = data['tree']
    if not tree or data['id'] != name.name or data['pixels'] != [width * data['scale'],600 * data['scale']]:
        failures.append('Invalid window evidence: ' + name.name)
    if name.with_suffix('.png').stat().st_size < 1024:
        failures.append('Missing image: ' + name.name)
    words = {item['label'] or item['value'] for item in tree}
    headings = [item['label'] or item['value'] for item in tree if item['role'] == 'AXHeading']
    title, *markers = scenes[scene]
    if not headings or headings[0] != copy[title] or any(copy[key] not in words for key in markers):
        failures.append('Wrong page or state: ' + name.name)
    if title == 'finderTools':
        paths = {word for word in words if word.startswith('/Volumes/')}
        if len(paths) != 1 or Path(next(iter(paths))).name not in words:
            failures.append('Directory detail does not match its current path: ' + name.name)
    if scene == '018':
        for key in ('wheel', 'autoQuit', 'cut'):
            expected = copy['setupAction'].replace('%@', copy[key], 1).replace('%@', copy['ax'])
            if not any(node['role'] == 'AXButton' and node['label'] == expected for node in tree):
                failures.append('Ambiguous setup action: ' + name.name + ' ' + key)
if failures:
    raise SystemExit('\n'.join(failures))
print('132 window records checked for dimensions, page and state. Visual review required.')
PY
