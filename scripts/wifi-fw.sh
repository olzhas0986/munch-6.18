#!/bin/bash
# Stage the QCA6390 (ath11k) firmware in out/kernel-fw and push it to the phone
# (/data/local/tmp/munch-fw), from where debug/munchwifi.sh lets the kernel load it.
#
# Not in the boot ramdisk: ath11k (built in) probes at ~2 s and gets amss.bin then, but asks
# for board-2.bin only once the firmware answers on QMI (~2.5 s), after first-stage init has
# switched root and freed the initramfs. So the probe at boot is left to fail cleanly (no
# firmware anywhere), and munchwifi adds the directory to firmware_class.path at
# post-fs-data and binds the device again.
#   amss.bin, m3.bin  from linux-firmware (pacman -S linux-firmware-atheros)
#   board-2.bin       the stock calibration, bd_l11rgl.elf (androidboot.hwc=GLOBAL) of the
#                     phone's modem firmware partition, wrapped as ~/mainline/scripts/
#                     make-firmware.py does for the 7.4 kernel (variant Xiaomi_POCO_F4).
#                     munchwifi copies the partition's qca6390/ and sdx55m/ to
#                     /data/local/tmp/munchfw once; pull it into out/modemfw.
# Nothing here is committed: firmware stays in out/ and on the phone.
#   --no-push  only stage
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
BD=$ACK/out/modemfw/qca6390/bd_l11rgl.elf
K=$ACK/out/kernel-fw
FW=$K/ath11k/QCA6390/hw2.0
LF=/usr/lib/firmware/ath11k/QCA6390/hw2.0
REMOTE=/data/local/tmp/munch-fw
mkdir -p "$FW"

if [ ! -s "$BD" ]; then
	mkdir -p "$ACK/out/modemfw"
	adb pull /data/local/tmp/munchfw/qca6390 "$ACK/out/modemfw/" >/dev/null ||
		{ echo "no $BD: boot our image once (munchwifi copies it), then rerun" >&2; exit 1; }
fi

for f in amss.bin m3.bin; do
	if [ -f "$LF/$f.zst" ]; then zstd -qdf "$LF/$f.zst" -o "$FW/$f"
	elif [ -f "$LF/$f" ]; then cp "$LF/$f" "$FW/$f"
	else echo "missing $LF/$f (pacman -S linux-firmware-atheros)" >&2; exit 1
	fi
done

python3 -I - "$BD" "$FW/board-2.bin" <<'PY'
import struct, sys
# As ~/mainline/scripts/make-firmware.py: names ath11k tries, most specific first.
NAMES = ["bus=pci,qmi-chip-id=0,qmi-board-id=255,variant=Xiaomi_POCO_F4",
         "bus=pci,qmi-chip-id=0"]
def element(ident, data):
    return struct.pack("<II", ident, len(data)) + data + bytes(-len(data) % 4)
board = open(sys.argv[1], "rb").read()
magic = b"QCA-ATH11K-BOARD\0"
names = b"".join(element(0, n.encode()) for n in NAMES)
out = magic + bytes(-len(magic) % 4) + element(0, names + element(1, board))
open(sys.argv[2], "wb").write(out)
PY
ls -la "$FW"

[ "${1:-}" = --no-push ] && exit 0
adb shell "rm -rf $REMOTE/ath11k && mkdir -p $REMOTE" </dev/null
adb push "$K/ath11k" "$REMOTE/" >/dev/null
adb shell "chmod -R a+rX $REMOTE && ls -lR $REMOTE" </dev/null
