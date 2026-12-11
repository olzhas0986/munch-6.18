#!/usr/bin/env bash
# Build the SDX55M userspace from ~/mainline/modem with the NDK (static) into out/modem.
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
SRC=$ACK/mainline/modem
OUT=$ACK/out/modem; mkdir -p "$OUT"
CC=$ACK/ndk/android-ndk-r27c/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android30-clang
"$CC" -O2 -static -Wall -o "$OUT/sdx55-boot" "$SRC/sdx55-boot.c"
"$CC" -O2 -static -Wall -o "$OUT/sdx55-qmi" "$SRC/sdx55-qmi.c"
"$CC" -O2 -static -Wall -o "$OUT/rmnetctl" "$SRC/rmnetctl.c"
ls -l "$OUT"
