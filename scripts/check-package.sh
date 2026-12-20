#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:?}"
bundle="$app/Contents"
ext="$bundle/PlugIns/MicaFinder.appex/Contents"
label=org.yuukias.mica.macos
read_key() { /usr/libexec/PlistBuddy -c "Print :$2" "$1"; }
test -x "$bundle/MacOS/Mica"
test -x "$ext/MacOS/MicaFinder"
plugins=("$bundle"/PlugIns/*.appex)
test "${#plugins[@]}" -eq 1
test "$(read_key "$bundle/Info.plist" CFBundleIdentifier)" = "$label"
test "$(read_key "$ext/Info.plist" CFBundleIdentifier)" = "$label.finder"
test "$(read_key "$ext/Info.plist" NSExtension:NSExtensionPointIdentifier)" = com.apple.FinderSync
test "$(read_key "$ext/Info.plist" NSExtension:NSExtensionPrincipalClass)" = MicaFinder.FinderSync
agent="$bundle/Library/LaunchAgents/$label.plist"
test "$(read_key "$agent" Label)" = "$label"
test "$(read_key "$agent" BundleProgram)" = Contents/MacOS/Mica
test "$(read_key "$agent" ProgramArguments:1)" = --background
group=com.apple.security.application-groups:0
for source in App/Mica.entitlements Finder/MicaFinder.entitlements; do
    test "$(read_key "$source" "$group")" = "group.$label"
done
test "$(read_key Finder/MicaFinder.entitlements com.apple.security.app-sandbox)" = true
for contents in "$bundle" "$ext"; do
    test -s "$contents/Resources/Notices.txt"
    cmp Shared/Copy.json "$contents/Resources/Copy.json"
done
test -s "$bundle/Resources/Mica.icns"
test -s "$bundle/Resources/compact.svg"
manifest="$(find "$bundle/Resources" -name Compatibility.json -print)"
test -n "$manifest"
cmp NoBadge/Resources/Compatibility.json "$manifest"
if [[ "${2:-unsigned}" == signed ]]; then
    for target in "$bundle/PlugIns/MicaFinder.appex" "$app"; do
        codesign --verify --strict --verbose=2 "$target"
        actual="$(codesign -d --entitlements - --xml "$target" 2>/dev/null | plutil -extract 'com\.apple\.security\.application-groups.0' raw -o - -)"
        test "$actual" = "group.$label"
    done
fi
printf 'Package structure and resources verified: %s\n' "$app"
