#!/bin/bash
# Create and re-open a disk image locally. Never submit or install anything.
set -euo pipefail
if [[ $# != 3 || "$(uname -s)" != Darwin || ( "$1" != preview && "$1" != distribution ) ]]; then
  echo "Usage on macOS: $0 {preview|distribution} RELEASE_APP NEW_FILE.dmg" >&2
  exit 2
fi
mode=$1
app=$2
output=$3
[[ -d "$app" && ! -L "$app" && "$output" == *.dmg && ! -e "$output" && ! -L "$output" ]] || {
  echo 'Use a real app directory and a new .dmg path.' >&2
  exit 2
}
host=io.easylinklabs.easylink
[[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == "$host" ]]
xcrun lipo "$app/Contents/MacOS/easylink" -verify_arch arm64 x86_64
codesign --verify --strict --deep --all-architectures "$app"

if [[ "$mode" == distribution ]]; then
  : "${TEAM_ID:?Apple team identifier required}"
  : "${APPLICATION_IDENTITY:?Developer ID Application identity required}"
  [[ "$TEAM_ID" =~ ^[A-Z0-9]{10}$ && "$APPLICATION_IDENTITY" != '-' ]]
  requirement="anchor apple generic and certificate leaf[subject.OU] = \"$TEAM_ID\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
  codesign --verify --strict --all-architectures -R="$requirement and identifier \"$host\"" "$app"
  xcrun stapler validate "$app"
  spctl --assess --type execute "$app"
else
  [[ ! -e "$app/Contents/Library/SystemExtensions" ]]
  codesign --display --verbose=2 "$app" 2>&1 | grep -Fx 'Signature=adhoc'
fi

parent="$(cd "$(dirname "$output")" && pwd -P)"
work="$(mktemp -d "$parent/.easylink-dmg.XXXXXX")"
mount="$work/mount"
mounted=no
cleanup() {
  if [[ "$mounted" == yes ]]; then
    hdiutil detach "$mount" || return 1
  fi
  rm -rf "$work"
}
trap cleanup EXIT
mkdir "$work/source" "$mount"
ditto "$app" "$work/source/EasyLink.app"
ln -s /Applications "$work/source/Applications"
image="$work/EasyLink.dmg"
hdiutil create -volname EasyLink -fs HFS+ -format UDZO -srcfolder "$work/source" "$image"
if [[ "$mode" == distribution ]]; then
  codesign --timestamp --sign "$APPLICATION_IDENTITY" "$image"
  codesign --verify --strict -R="$requirement" "$image"
else
  codesign --timestamp=none --sign - "$image"
  codesign --verify --strict "$image"
fi
hdiutil verify "$image"
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$image"
mounted=yes
[[ "$(readlink "$mount/Applications")" == /Applications ]]
copy="$mount/EasyLink.app"
codesign --verify --strict --deep --all-architectures "$copy"
for part in Info.plist MacOS/easylink Frameworks/libeasylink_core.dylib _CodeSignature/CodeResources; do
  cmp "$app/Contents/$part" "$copy/Contents/$part"
done
if [[ "$mode" == distribution ]]; then
  xcrun stapler validate "$copy"
fi
hdiutil detach "$mount"
mounted=no
# Same filesystem. Publish only a verified image, without replacing another file.
ln "$image" "$output"
shasum -a 256 "$output"
