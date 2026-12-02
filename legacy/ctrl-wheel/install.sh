#!/bin/bash
set -euo pipefail
umask 077

src="$(cd "$(dirname "$0")" && pwd -P)"
label=org.yuukias.acrobat-ctrl-wheel
name="Ctrl Wheel.app"
apps="$HOME/Applications"
app="$apps/$name"
legacy="$apps/Acrobat Ctrl Wheel.app"
agent="$HOME/Library/LaunchAgents/$label.plist"
# Keep the previous log and lock directory so old and new binaries share one lock.
logs="$HOME/Library/Logs/AcrobatCtrlWheel"
domain="gui/$(id -u)"
job="$domain/$label"

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

signed_bundle() {
    [ -d "$1" ] && [ ! -L "$1" ] &&
        /usr/bin/codesign --verify --strict --test-requirement="=identifier \"$label\"" "$1"
}

prepare() {
    local stage="$1"
    local bundle="$stage/$name"
    mkdir -p "$stage"
    mkdir "$bundle"
    mkdir -p "$bundle/Contents/MacOS"
    cp "$src/Info.plist" "$bundle/Contents/Info.plist"
    /usr/bin/swiftc -parse-as-library -warnings-as-errors -O -module-cache-path "$stage/module-cache" \
        "$src/CtrlWheel.swift" -o "$bundle/Contents/MacOS/CtrlWheel"
    /usr/bin/codesign --force --sign - --identifier "$label" "$bundle"
    signed_bundle "$bundle"
    /usr/bin/plutil -lint "$bundle/Contents/Info.plist" "$src/$label.plist"
}

job_info() {
    /bin/launchctl print "$job" 2>/dev/null
}

job_field() {
    /usr/bin/awk -v key="$1" '$1 == key && $2 == "=" { sub(/^[[:space:]]*[^ ]+ = /, ""); print; exit }'
}

helper_pids() {
    local rc=0
    /usr/bin/pgrep -u "$(id -u)" -x 'AcrobatCtrlWheel|CtrlWheel' || rc=$?
    [ "$rc" -le 1 ]
}

wait_for_no_helper() {
    local pid attempt
    for ((attempt=0; attempt<50; attempt++)); do
        pid="$(helper_pids)" || return 1
        [ -n "$pid" ] || return 0
        sleep 0.2
    done
    return 1
}

install_bundle() (
    local candidate="$1/$name"
    local destination="$app/Contents/MacOS/CtrlWheel"
    local legacy_bin="$legacy/Contents/MacOS/AcrobatCtrlWheel"
    local service_log="$logs/service.log"
    local previous= old_bin= info= old_pid= pids= stage= config= backup=
    local was_loaded=false stopped=false installed=false keep=false
    local offset recent pid attempt

    signed_bundle "$candidate" || fail "Invalid signed candidate: $candidate"
    [ "$(/usr/bin/plutil -extract CFBundleExecutable raw "$candidate/Contents/Info.plist")" = CtrlWheel ]
    /bin/launchctl print "$domain" >/dev/null
    mkdir -p "$apps" "$(dirname "$agent")" "$logs"
    mkdir "$logs/.update-lock" || fail "Another Ctrl Wheel installation is in progress."

    restore_previous() {
        if job_info >/dev/null; then
            /bin/launchctl bootout "$job" || return 1
        fi
        wait_for_no_helper || return 1
        if $installed; then /bin/mv "$app" "$stage/rejected" || return 1; fi
        if [ -e "$backup/bundle" ]; then /bin/mv "$backup/bundle" "$previous" || return 1; fi
        if [ -f "$backup/agent" ]; then
            /bin/mv -f "$backup/agent" "$agent" || return 1
        else
            /bin/rm -f "$agent" || return 1
        fi
        if $was_loaded; then /bin/launchctl bootstrap "$domain" "$agent" || return 1; fi
    }

    cleanup() {
        local rc=$?
        trap - EXIT HUP INT TERM
        if $stopped && ! $keep; then
            if restore_previous; then
                printf '%s\n' "Restored the previous Ctrl Wheel installation." >&2
            else
                printf 'Rollback incomplete. Recovery files: %s\n' "$backup" >&2
                rc=1
            fi
        fi
        if [ -n "$config" ]; then /bin/rm -f "$config"; fi
        if [ -n "$stage" ]; then /bin/rm -rf "$stage"; fi
        rmdir "$logs/.update-lock"
        return "$rc"
    }
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' HUP TERM

    if [ -e "$legacy" ] || [ -L "$legacy" ]; then
        [ ! -e "$app" ] && [ ! -L "$app" ] || fail "Both Ctrl Wheel App paths exist. Resolve the duplicate before installing."
        previous="$legacy"
        old_bin="$legacy_bin"
    elif [ -e "$app" ] || [ -L "$app" ]; then
        previous="$app"
        old_bin="$destination"
    fi
    if [ -n "$previous" ]; then
        signed_bundle "$previous" || fail "Existing App has an unexpected signature: $previous"
    fi
    if [ -e "$agent" ] || [ -L "$agent" ]; then
        [ -f "$agent" ] && [ ! -L "$agent" ] &&
            [ "$(/usr/bin/plutil -extract Label raw "$agent")" = "$label" ] &&
            [ -n "$old_bin" ] &&
            [ "$(/usr/bin/plutil -extract ProgramArguments.0 raw "$agent")" = "$old_bin" ] ||
            fail "Unexpected configuration in $agent"
    fi
    if /bin/launchctl print "$domain/org.yuukias.ctrl-wheel" >/dev/null 2>&1 ||
       [ -e "$(dirname "$agent")/org.yuukias.ctrl-wheel.plist" ]; then
        fail "Unexpected second Ctrl Wheel LaunchAgent."
    fi
    if info="$(job_info)"; then
        was_loaded=true
        [ -f "$agent" ] && [ "$(job_field program <<< "$info")" = "$old_bin" ] &&
            [ "$(job_field path <<< "$info")" = "$agent" ] || fail "Loaded job does not match $agent"
        old_pid="$(job_field pid <<< "$info")"
    fi
    pids="$(helper_pids)"
    [ "$pids" = "$old_pid" ] || fail "A Ctrl Wheel process is running outside the expected LaunchAgent."

    stage="$(mktemp -d "$apps/.ctrl-wheel-stage.XXXXXX")"
    config="$(mktemp "$(dirname "$agent")/.$label.XXXXXX")"
    /usr/bin/ditto "$candidate" "$stage/bundle"
    signed_bundle "$stage/bundle"
    cp "$src/$label.plist" "$config"
    /usr/bin/plutil -replace ProgramArguments -json '[]' "$config"
    /usr/bin/plutil -insert ProgramArguments.0 -string "$destination" "$config"
    /usr/bin/plutil -replace StandardOutPath -string "$service_log" "$config"
    /usr/bin/plutil -replace StandardErrorPath -string "$service_log" "$config"
    /usr/bin/plutil -lint "$config"
    touch "$service_log"
    if [ "$previous" = "$app" ] && [ -n "$old_pid" ] &&
       cmp -s "$candidate/Contents/MacOS/CtrlWheel" "$destination" &&
       cmp -s "$candidate/Contents/Info.plist" "$app/Contents/Info.plist" &&
       cmp -s "$config" "$agent" &&
       /usr/bin/grep -Fxq "ready pid=$old_pid mode=ctrl-wheel" "$service_log"; then
        printf 'Ctrl Wheel is already ready (PID %s).\n' "$old_pid"
        return 0
    fi
    offset="$(/usr/bin/stat -f %z "$service_log")"
    backup="$(mktemp -d "$logs/backup.XXXXXX")"
    [ "$(/usr/bin/stat -f %d "$stage")" = "$(/usr/bin/stat -f %d "$backup")" ] ||
        fail "App rollback requires Applications and the backup directory on the same volume."
    if [ -f "$agent" ]; then cp -p "$agent" "$backup/agent"; fi
    if [ -n "$previous" ]; then printf '%s\n' "$previous" > "$backup/path"; fi

    if $was_loaded; then /bin/launchctl bootout "$job"; fi
    stopped=true
    wait_for_no_helper || fail "The previous Ctrl Wheel process did not exit."
    if [ -n "$previous" ]; then /bin/mv "$previous" "$backup/bundle"; fi
    /bin/mv "$stage/bundle" "$app"
    installed=true
    signed_bundle "$app"
    [ ! -e "$legacy" ] && [ ! -L "$legacy" ] || fail "The old App path still exists."
    /bin/mv -f "$config" "$agent"
    /bin/launchctl bootstrap "$domain" "$agent"

    for ((attempt=0; attempt<50; attempt++)); do
        recent="$(/usr/bin/tail -c "+$((offset+1))" "$service_log")"
        info="$(job_info)"
        pid="$(job_field pid <<< "$info")"
        if [[ "$pid" =~ ^[0-9]+$ ]] && [[ "$recent" == *"ready pid=$pid mode=ctrl-wheel"* ]]; then
            [ "$(helper_pids)" = "$pid" ] || fail "Ctrl Wheel instance count is not one."
            keep=true
            printf 'Ctrl Wheel ready (PID %s). Rollback files: %s\n' "$pid" "$backup"
            return 0
        fi
        if [[ "$recent" == *"accessibility-required"* ]]; then
            wait_for_no_helper || fail "The untrusted instance did not exit."
            keep=true
            printf 'Authorize %s and start the same LaunchAgent. Rollback files: %s\n' "$app" "$backup" >&2
            return 77
        fi
        sleep 0.2
    done
    fail "Ctrl Wheel did not report a ready scroll tap."
)

case "${1-}" in
    --prepare)
        [ "$#" -eq 2 ]
        prepare "$2"
        ;;
    --install|--update)
        [ "$#" -eq 2 ]
        install_bundle "$2"
        ;;
    "")
        [ "$#" -eq 0 ]
        stage="$(mktemp -d)"
        trap 'rm -rf "$stage"' EXIT
        prepare "$stage"
        install_bundle "$stage"
        ;;
    *)
        printf 'Usage: %s [--prepare DIR | --install DIR | --update DIR]\n' "$0" >&2
        exit 2
        ;;
esac
