#!/bin/bash
# Local Developer ID build. No credentials are read from the repository.
# No upload, system installation or activation occurs here.
set -euo pipefail
if [[ $# != 4 || "$(uname -s)" != Darwin ]]; then
  echo "Usage on macOS: $0 RELEASE_APP HOST_PROFILE EXTENSION_PROFILE NEW_OUTPUT_DIR" >&2
  exit 2
fi
: "${TEAM_ID:?Apple team identifier required}"
: "${APPLICATION_IDENTITY:?Developer ID Application identity required}"
: "${INSTALLER_IDENTITY:?Developer ID Installer identity required}"
[[ "$TEAM_ID" =~ ^[A-Z0-9]{10}$ && "$APPLICATION_IDENTITY" != '-' && "$INSTALLER_IDENTITY" != '-' ]]
[[ -d "$1" && ! -L "$1" && -f "$2" && -f "$3" && ! -e "$4" && ! -L "$4" ]]
repo="$(cd "$(dirname "$0")/.." && pwd -P)"
drivers="$repo/../EasyLink-Drivers"
pinned="$(awk '/^  MAC_DRIVERS_REV:/ {print $2}' "$repo/.github/workflows/apple.yml")"
[[ "$pinned" =~ ^[a-f0-9]{40}$ && "$(git -C "$drivers" rev-parse HEAD)" == "$pinned" ]]
[[ -z "$(git -C "$drivers" status --porcelain -- macos)" ]]
host=io.easylinklabs.easylink
[[ "$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist")" == "$host" ]]
[[ ! -e "$1/Contents/Library/SystemExtensions" ]]
for plugin in easylink_camera easylink_mac_audio; do
  xcrun lipo "$1/Contents/Frameworks/$plugin.framework/$plugin" -verify_arch arm64 x86_64
done
xcrun lipo "$1/Contents/MacOS/easylink" -verify_arch arm64 x86_64
parent="$(cd "$(dirname "$4")" && pwd -P)"
work="$(mktemp -d "$parent/.easylink.XXXXXX")"
trap 'rm -rf "$work"' EXIT
security cms -D -i "$2" -o "$work/profile.plist"
python3 "$repo/tool/mac_profile.py" "$work/profile.plist" "$TEAM_ID" "$work/rights.plist"
stage="$work/packages"
app="$stage/EasyLink.app"
mkdir "$stage"
ditto --norsrc "$1" "$app"
cp "$2" "$app/Contents/embedded.provisionprofile"
bash "$drivers/macos/camera/build-extension.sh" "$app/Contents/Library/SystemExtensions" \
  "$TEAM_ID" "$APPLICATION_IDENTITY" "$3"
cmake -S "$drivers/macos/audio" -B "$work/hal" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES='arm64;x86_64' -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
  -DEASYLINK_TEAM_ID="$TEAM_ID" -DBUILD_TESTING=OFF
cmake --build "$work/hal" --parallel 3 --target EasyLinkMicrophone
bash "$drivers/macos/audio/package.sh" "$work/hal" "$stage" "$TEAM_ID" \
  "$APPLICATION_IDENTITY" "$INSTALLER_IDENTITY"
# Sign nested code inside-out. Never use --deep for signing, which can
# overwrite the camera extension's separate entitlements.
while IFS= read -r -d '' nested; do
  codesign --force --timestamp --options runtime --sign "$APPLICATION_IDENTITY" "$nested"
done < <(find -d "$app/Contents/Frameworks" \( -type d -name '*.framework' -o -type f -name '*.dylib' \) -print0)
codesign --force --timestamp --options runtime --sign "$APPLICATION_IDENTITY" \
  --entitlements "$work/rights.plist" "$app"
codesign --verify --deep --strict --all-architectures \
  -R="anchor apple generic and identifier \"$host\" and certificate leaf[subject.OU] = \"$TEAM_ID\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists" "$app"
ditto -c -k --keepParent "$app" "$stage/EasyLink-Mac-notary.zip"
mv "$stage" "$4"
echo 'Developer ID signing complete. Notarize and staple the app and microphone package before distribution.'
