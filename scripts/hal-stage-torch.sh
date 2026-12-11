#!/bin/bash
# Build the flashlight-only camera module (hal/torch) and stage it over CamX in out/gfx/vendor,
# which scripts/gfx-push.sh puts on the phone and debug/munchgfx.sh lays over /vendor.
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
A=$ACK/gfx/aosp
CC=$ACK/ndk/android-ndk-r27c/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android34-clang
OUT=$ACK/out/gfx/vendor/lib64/hw
mkdir -p "$OUT"
$CC -O2 -Wall -Werror -shared -fPIC -fvisibility=hidden -s \
	-I"$A/libhardware/include" -I"$A/media/camera/include" -I"$A/core/libsystem/include" \
	-I"$A/core/libcutils/include" -I"$A/native/libs/nativewindow/include" \
	-I"$A/native/libs/arect/include" \
	-o "$OUT/camera.qcom.so" "$ACK/hal/torch/camera_torch.c" \
	${VFS:-$ACK/vfs}/lib64/libcamera_metadata.so -llog
ls -l "$OUT/camera.qcom.so"
