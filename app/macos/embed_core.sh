#!/bin/sh
# Embed the matching core before Xcode signs the whole application bundle.
set -eu
case "$CONFIGURATION" in
    Debug) src="$PROJECT_DIR/native/libeasylink_core.dylib" ;;
    Release|Profile) src="$PROJECT_DIR/native/release/libeasylink_core.dylib" ;;
    *) exit 0 ;;
esac
dest="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}/libeasylink_core.dylib"
if [ -f "$src" ]; then
    mkdir -p "$(dirname "$dest")"
    install -m 755 "$src" "$dest"
    if [ "${CODE_SIGNING_ALLOWED:-YES}" != NO ]; then
        codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$dest"
    fi
else
    # Do not keep a stale library after returning to a UI-only build.
    rm -f "$dest"
fi
