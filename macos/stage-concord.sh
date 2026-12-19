#!/bin/sh
set -eu
dist="$SRCROOT/../libclash/concord/macos"
[ -f "$dist/manifest.json" ] || exit 0
bin="$TARGET_BUILD_DIR/$EXECUTABLE_FOLDER_PATH"
resources="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/concord"
mkdir -p "$bin" "$resources"
# Only Mach-O code belongs in Contents/MacOS. The core resolves its pinned
# sidecars relative to its own executable, and re-signing them breaks the pin.
for name in manifest.json LICENSE THIRD_PARTY_NOTICES.md; do
  cp -f "$dist/$name" "$resources/$name"
done
for name in libconcord_tsnet.dylib libconcord_easytier.dylib; do
  cp -f "$dist/$name" "$bin/$name"
  cmp "$bin/$name" "$dist/$name"
  codesign --verify "$bin/$name"
done
cp -f "$dist/concord" "$bin/ConcordCore"
codesign --force --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$bin/ConcordCore"
