#!/bin/bash
# One macOS target family. The caller must verify the external volume and
# monitor machine-wide pressure throughout this command.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${MICA_BUILD_ROOT:?}" "${DEVELOPER_DIR:?}" "${TMPDIR:?}"
root="$(cd "$MICA_BUILD_ROOT" && pwd -P)"
temp="$(cd "$TMPDIR" && pwd -P)"
[[ "$root" == /* && "$root" != / && "$root" == "$MICA_BUILD_ROOT" && -w "$root" && "$temp" == "$root/"* ]] || exit 2
case "${1:-Release}" in
    Release) config=Release; flags=() ;;
    # Keep the inspection marker in the executable, not Xcode's debug dylib.
    Isolation) config=Debug; flags=(ENABLE_DEBUG_DYLIB=NO "SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG MICA_ISOLATION") ;;
    *) echo "Expected Release or Isolation" >&2; exit 2 ;;
esac
if [[ "${2:-unsigned}" == unsigned ]]; then
    flags+=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
elif [[ "$2" != signed ]]; then
    exit 2
else
    : "${MICA_DEVELOPMENT_TEAM:?}"
    flags+=("DEVELOPMENT_TEAM=$MICA_DEVELOPMENT_TEAM")
fi
work="$root/xcode"
mkdir -p "$work"/{DerivedData,Packages,PackageCache,Results,ModuleCache}
result="$(mktemp -d "$work/Results/$config.XXXXXXXX")"
export CLANG_MODULE_CACHE_PATH="$work/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$root/swift/modules"
xcodebuild -project Mica.xcodeproj -scheme Mica -configuration "$config" \
    -destination "platform=macOS,arch=$(uname -m)" -jobs 1 -parallel-testing-enabled NO \
    -derivedDataPath "$work/DerivedData" -clonedSourcePackagesDirPath "$work/Packages" \
    -packageCachePath "$work/PackageCache" -resultBundlePath "$result/build.xcresult" \
    -disableAutomaticPackageResolution -skipPackageUpdates \
    "MODULE_CACHE_DIR=$work/ModuleCache" "COMPILER_INDEX_STORE_ENABLE=NO" \
    "SWIFT_COMPILATION_MODE=singlefile" 'OTHER_SWIFT_FLAGS=$(inherited) -j1' \
    "ONLY_ACTIVE_ARCH=YES" "${flags[@]}" build
app="$work/DerivedData/Build/Products/$config/Mica.app"
bash scripts/check-package.sh "$app" "${2:-unsigned}"
