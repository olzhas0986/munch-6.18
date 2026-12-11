#!/bin/bash
# Build tinymix, tinyplay, tinycap and tinypcminfo (AOSP external/tinyalsa, shallow clone in
# gfx/aosp/tinyalsa) as arm64 binaries and push them to /data/local/tmp/tiny*.
#   --no-push  only build
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
S=$ACK/gfx/aosp/tinyalsa
O=$ACK/out/tools/tinyalsa
CC=$ACK/ndk/android-ndk-r27c/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android34-clang
mkdir -p "$O"
LIB="$S/pcm.c $S/pcm_hw.c $S/pcm_plugin.c $S/mixer.c $S/mixer_hw.c $S/mixer_plugin.c $S/snd_utils.c"
for t in tinymix tinyplay tinycap tinypcminfo; do
	$CC -O2 -I"$S/include" -o "$O/$t" "$S/$t.c" $LIB -ldl
done
ls -l "$O"
[ "${1:-}" = --no-push ] && exit 0
adb push "$O"/tiny* /data/local/tmp/ >/dev/null
