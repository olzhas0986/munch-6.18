#!/bin/bash
# Stage the speaker amplifier firmware and the speaker protection tuning in out/kernel-fw and
# push them to /data/local/tmp/munch-audio/fw, from where debug/munchaudio.sh lets the kernel load them.
#   tfa98xx.cnt   NXP's container from the vendor partition (stock dump ~/gki/crdroid/vfs)
#   speakers.bin  made from the vendor's calibration database (ACDB) by
#                 ~/mainline/scripts/make-speaker-tuning.py
# The audio DSP firmware itself comes from the modem partition (/vendor/firmware_mnt/image).
# Vendor data: stays in out/ and on the phone, never committed.
#   --no-push  only stage
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
VFS=${VFS:-$ACK/vfs}
K=$ACK/out/kernel-fw
FW=$K/qcom/sm8250/xiaomi/munch
REMOTE=/data/local/tmp/munch-audio/fw
mkdir -p "$FW"
cp "$VFS/firmware/tfa98xx.cnt" "$FW/"
python3 -I $ACK/mainline/scripts/make-speaker-tuning.py "$VFS/etc/acdbdata/Tutu" "$FW/speakers.bin"
ls -l "$FW"

[ "${1:-}" = --no-push ] && exit 0
adb shell "mkdir -p $REMOTE" </dev/null
adb push "$K/qcom" "$REMOTE/" >/dev/null
adb shell "chmod -R a+rX $REMOTE && ls -lR $REMOTE/qcom" </dev/null
