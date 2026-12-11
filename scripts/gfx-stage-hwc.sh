#!/bin/bash
# Put the NDK build of drm_hwcomposer (gfx/hwc → gfx/build/hwc) into out/gfx/vendor for
# scripts/gfx-push.sh, at the path of the QTI composer service so that the stock
# vendor.qti.hardware.display.composer service definition starts it.
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
STRIP=$ACK/ndk/android-ndk-r27c/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip
ninja -C "$ACK/gfx/build/hwc" >/dev/null
mkdir -p "$ACK/out/gfx/vendor/bin/hw"
"$STRIP" -o "$ACK/out/gfx/vendor/bin/hw/vendor.qti.hardware.display.composer-service" \
	"$ACK/gfx/build/hwc/android.hardware.composer.hwc3-service.drm"
ls -l "$ACK/out/gfx/vendor/bin/hw/"
