#!/bin/bash
# Build the tinyalsa audio HAL (hal/audio) and stage it, with its audio policy, over QTI's in
# out/gfx/vendor, which scripts/gfx-push.sh puts on the phone. The stock audio service is
# 32 bit.
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
A=$ACK/gfx/aosp
T=$A/tinyalsa
CC=$ACK/ndk/android-ndk-r27c/toolchains/llvm/prebuilt/linux-x86_64/bin/armv7a-linux-androideabi34-clang
G=$ACK/out/gfx
mkdir -p "$G/vendor/lib/hw" "$G/vendor/etc"
$CC -O2 -Wall -Wno-unused-function -shared -fPIC -fvisibility=hidden -s \
	-I"$T/include" -I"$A/libhardware/include" -I"$A/media/audio/include" \
	-I"$A/core/libsystem/include" -I"$A/core/libcutils/include" \
	-o "$G/vendor/lib/hw/audio.primary.kona.so" "$ACK/hal/audio/audio_hw.c" \
	"$T/pcm.c" "$T/pcm_hw.c" "$T/pcm_plugin.c" "$T/mixer.c" "$T/mixer_hw.c" \
	"$T/mixer_plugin.c" "$T/snd_utils.c" -llog -ldl
cp "$ACK/hal/audio/audio_policy_configuration.xml" "$G/vendor/etc/"
touch "$G/overlays"
grep -q '^lib/hw ' "$G/overlays" || echo 'lib/hw u:object_r:same_process_hal_file:s0' >> "$G/overlays"
ls -l "$G/vendor/lib/hw/audio.primary.kona.so" "$G/vendor/etc/audio_policy_configuration.xml"
