#!/bin/sh
# Xcode Runner build phase. Sign embedded code before Xcode signs the .app.
set -eu
src="${PROJECT_DIR}/native/libeasylink_core.dylib"
dest="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}/libeasylink_core.dylib"
if [ "${CONFIGURATION}" = Debug ] && [ -f "$src" ]; then
    mkdir -p "$(dirname "$dest")"
    install -m 755 "$src" "$dest"
    codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$dest"
fi
