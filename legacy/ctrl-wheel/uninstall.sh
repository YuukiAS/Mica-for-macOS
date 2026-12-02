#!/bin/bash
set -euo pipefail

label=org.yuukias.acrobat-ctrl-wheel
job="gui/$(id -u)/$label"
agent="$HOME/Library/LaunchAgents/$label.plist"
logs="$HOME/Library/Logs/AcrobatCtrlWheel"
legacy="$HOME/Applications/Acrobat Ctrl Wheel.app"

if [ -e "$legacy" ] || [ -L "$legacy" ]; then
    [ -d "$legacy" ] && [ ! -L "$legacy" ] &&
        /usr/bin/codesign --verify --strict --test-requirement="=identifier \"$label\"" "$legacy"
fi

mkdir -p "$logs"
mkdir "$logs/.update-lock" || { printf '%s\n' "Another Ctrl Wheel operation is in progress." >&2; exit 1; }
trap 'rmdir "$logs/.update-lock"' EXIT
if /bin/launchctl print "$job" >/dev/null 2>&1; then
    /bin/launchctl bootout "$job"
fi

# Check the shared lock in case a bundle was launched manually.
# Retire the legacy bundle under the lock while preserving the current App and grant.
/usr/bin/python3 - "$logs/instance.lock" "$legacy" "$agent" <<'PY'
import fcntl
import os
from pathlib import Path
import tempfile
import sys

lock_path, legacy, agent = map(Path, sys.argv[1:])
fd = os.open(lock_path, os.O_WRONLY | os.O_CREAT | os.O_NOFOLLOW, 0o600)
with os.fdopen(fd, "wb") as lock:
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        raise SystemExit("Ctrl Wheel is still running outside LaunchAgent. Quit it before uninstalling.")
    if legacy.exists():
        with tempfile.TemporaryDirectory(prefix=".ctrl-wheel-uninstall.", dir=legacy.parent) as stage:
            legacy.rename(Path(stage) / "bundle")
    agent.unlink(missing_ok=True)
PY
printf '%s\n' "Ctrl Wheel LaunchAgent removed. The current signed App is retained for reinstallation."
