#!/bin/bash
# Build the HCI user channel Bluetooth HAL (hal/bluetooth) and stage it over QTI's service in
# out/gfx/vendor, which scripts/gfx-push.sh puts on the phone. Its VINTF declaration and the
# firmware links are in debug/munchhwc.rc and debug/munchwifi.sh.
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
A=$ACK/gfx/aosp
API=$A/interfaces/bluetooth/aidl/aidl_api/android.hardware.bluetooth/1
O=$ACK/out/hal/bluetooth-aidl
CXX=$ACK/ndk/android-ndk-r27c/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android35-clang++
OUT=$ACK/out/gfx/vendor/bin/hw
rm -rf "$O"; mkdir -p "$O/src" "$O/include" "$OUT"
aidl --lang=ndk --structured --stability=vintf --min_sdk_version=33 --version=1 \
	--hash="$(tail -1 "$API/.hash")" -I "$API" -o "$O/src" -h "$O/include" $(find "$API" -name '*.aidl')
$CXX -O2 -std=gnu++20 -Wall -Wno-unused-parameter -fno-exceptions -fno-rtti -static-libstdc++ -s \
	-I"$O/include" -I"$A/native/libs/binder/ndk/include_platform" \
	-I"$A/native/libs/binder/ndk/include_cpp" -I"$A/native/libs/binder/ndk/include_ndk" \
	-o "$OUT/android.hardware.bluetooth@1.0-service-qti" "$ACK/hal/bluetooth/bluetooth.cpp" \
	$(find "$O/src" -name '*.cpp') \
	"$ACK/gfx/devlibs/stub/libbinder_ndk.so" -llog -Wl,--allow-shlib-undefined
ls -l "$OUT/android.hardware.bluetooth@1.0-service-qti"
