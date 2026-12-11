#!/bin/bash
# Push the video codec firmware next to the other firmware of our kernel
# (/data/local/tmp/munch-fw). It is the signed image of the phone itself:
# /vendor/firmware_mnt/image/venus.{mdt,bNN}, pulled from stock into out/modemfw/venus.
# The mdt loader takes a split image under the name of the DT (venus.mbn).
# Nothing here is committed.
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
SRC=$ACK/out/modemfw/venus
K=$ACK/out/kernel-fw/qcom/sm8250/xiaomi/munch
REMOTE=/data/local/tmp/munch-fw/qcom/sm8250/xiaomi/munch
mkdir -p "$K"
cp "$SRC"/venus.b?? "$K/"
cp "$SRC/venus.mdt" "$K/venus.mbn"
A=(adb ${ADB_SERIAL:+-s "$ADB_SERIAL"})
T=/data/local/tmp/venus-fw.tmp
"${A[@]}" shell "mkdir -p $T" </dev/null
"${A[@]}" push "$K"/venus.* "$T/" >/dev/null
# the directories under munch-fw belong to root
"${A[@]}" shell "su -c 'mkdir -p $REMOTE && cp $T/venus.* $REMOTE/ && chmod -R a+rX /data/local/tmp/munch-fw && ls -l $REMOTE' && rm -rf $T" </dev/null
