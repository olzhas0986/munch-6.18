#!/bin/bash
# Pack out/munch into a header v2 boot image for `fastboot boot` (RAM only, nothing is flashed).
#
# ABL takes the DTB from a v2 image itself (not from vendor_boot), applies the dtbo partition
# to it, and boots. Layout as in gki-out/boot-android.img, which reached the Android desktop:
#   kernel  Image.gz of this tree
#   ramdisk ramdisk/android-base.cpio (vendor ramdisk without recovery + generic ramdisk,
#           taken from that image, see ramdisk/SOURCE.sha256) [+ ramdisk/overlay/ if present]
#   dtb     sm8250-xiaomi-munch.dtb with inert targets for the 133 labels of the stock dtbo
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
B=$ACK/out/munch/arch/arm64/boot
OUT=$ACK/out/boot; mkdir -p "$OUT"
LABELS=$ACK/mainline/uboot/dtbo-labels.txt

CMDLINE="androidboot.hardware=qcom androidboot.memcg=1
 androidboot.usbcontroller=a600000.dwc3 androidboot.fstab_suffix=qcom
 androidboot.init_fatal_reboot_target=bootloader
 cgroup.memory=nokmem,nosocket reboot=panic_warm
 clk_ignore_unused pd_ignore_unused firmware_class.path=/vendor/firmware_mnt/image,/vendor/firmware qcom_ice.use_wrapped_keys=1 qcom_scm.qseecom_allow_rpmb=1

 selinux_force_permissive audit=0 printk.devkmsg=on log_buf_len=4M ignore_loglevel panic=5"
# ABL passes only the first 512 bytes (boot_img_hdr cmdline), extra_cmdline is dropped.
# MUNCHLOG=0 to boot without the /data logger (debug/munchlog.*): init then
# reads debug/munchlog.rc from the DT instead of /system/etc/init/hw/init.rc.
MUNCHLOG=${MUNCHLOG:-1}
DBGNODE=/proc/device-tree/munchdbg
[ "$MUNCHLOG" = 1 ] && CMDLINE="androidboot.init_rc=$DBGNODE/rc $CMDLINE"
CMDLINE=$(echo $CMDLINE)
[ ${#CMDLINE} -lt 512 ] || { echo "cmdline is ${#CMDLINE} bytes, ABL keeps 511" >&2; exit 1; }

# Android names the boot device after the downstream DT (androidboot.boot_devices=soc/1d84000.ufshc
# from ABL) and the vendor uses /sys/devices/platform/soc/... paths: rename soc@0 to soc.
# The vendor rc files also write the downstream UDC name a600000.dwc3 into the gadget
# (init.target.rc: vendor.usb.controller), so name the dwc3 node dwc3@a600000.
# The GPU zap shader is taken from the vendor partition (/vendor/firmware/a650_zap.mdt).
# With MUNCHLOG=1 the logger rc and script ride along as /munchdbg properties,
# which the kernel shows as files under $DBGNODE.
DTB=$B/dts/qcom/sm8250-xiaomi-munch.dtb
dtsstr() { python3 -I -c 'import sys,json; print(json.dumps(open(sys.argv[1]).read()))' "$1"; }
{
	dtc -q -I dtb -O dts "$DTB" | sed -e 's/^\tsoc@0 {$/\tsoc {/' \
		-e 's/^\t\t\tusb@a600000 {$/\t\t\tdwc3@a600000 {/' \
		-e 's|"qcom/sm8250/xiaomi/munch/a650_zap.mdt"|"a650_zap.mdt"|' \
		-e 's|"/soc@0/|"/soc/|g'
	# ABL's stock dtbo overlays replace the root compatible and model (qcom,kona-mtp);
	# CONFIG_QCOM_ABL_DT_FIXUP puts these copies back.
	echo "/ { mainline-compatible = $(fdtget "$DTB" / compatible | sed 's/[^ ]*/"&"/g; s/" "/", "/g');"
	echo "	mainline-model = \"$(fdtget -t s "$DTB" / model)\"; };"
	if [ "$MUNCHLOG" = 1 ]; then
		echo "/ { munchdbg { rc = $(dtsstr "$ACK/debug/munchlog.rc");"
		echo "	sh = $(dtsstr "$ACK/debug/munchlog.sh");"
		echo "	gfx = $(dtsstr "$ACK/debug/munchgfx.sh");"
		echo "	wifi = $(dtsstr "$ACK/debug/munchwifi.sh");"
		echo "	modem = $(dtsstr "$ACK/debug/munchmodem.sh");"
		echo "	audio = $(dtsstr "$ACK/debug/munchaudio.sh");"
		echo "	vendor = $(dtsstr "$ACK/debug/munchvendor.rc");"
		[ "${MUNCHHWC:-1}" = 1 ] && echo "	hwc = $(dtsstr "$ACK/debug/munchhwc.rc");"
		echo "}; };"
	fi
} | dtc -q -I dts -O dtb -o "$OUT/munch-android.dtb"
python3 -I $ACK/mainline/scripts/add-dtbo-sink.py "$LABELS" \
	"$OUT/munch-android.dtb" "$OUT/munch-abl.dtb"

cp "$ACK/ramdisk/android-base.cpio" "$OUT/ramdisk.cpio"
if [ -d "$ACK/ramdisk/overlay" ]; then
	# Later cpio entries replace earlier ones when the kernel unpacks the initramfs.
	(cd "$ACK/ramdisk/overlay" && find . | cpio -o -H newc -R 0:0 --quiet) >> "$OUT/ramdisk.cpio"
fi
if [ -d "$ACK/out/ramdisk-fw" ]; then
	# Firmware for built-in drivers that probe before /vendor is mounted (scripts/wifi-fw.sh).
	(cd "$ACK/out/ramdisk-fw" && find . | cpio -o -H newc -R 0:0 --quiet) >> "$OUT/ramdisk.cpio"
fi
# The ROM was made for the 4.19 kernel and tells the BPF loader the kernel is
# 5.10 (ro.bpf.kver_override in /product). On 6.18 netd then checks the 5.10
# programs against 6.18 behaviour, aborts, and init reboots. Override it with
# the real version through the debug ramdisk props, which first-stage init
# honours on an unlocked device and which are loaded after every build.prop.
KREL=$(cat "$ACK/out/munch/include/config/kernel.release")
DBG="$OUT/debug-overlay"
rm -rf "$DBG"; mkdir -p "$DBG"
: > "$DBG/force_debuggable"
cat > "$DBG/adb_debug.prop" <<EOP
ro.bpf.kver_override=${KREL%%-*}
# What boot-debug.img gives a user build: adb without auth, adb root
ro.debuggable=1
ro.force.debuggable=1
ro.adb.secure=0
EOP
(cd "$DBG" && find . | cpio -o -H newc -R 0:0 --quiet) >> "$OUT/ramdisk.cpio"
gzip -9nf "$OUT/ramdisk.cpio"

# Bootconfig appended to the initrd (CONFIG_CMDLINE has "bootconfig"): its kernel.*
# keys are added to the kernel command line, so they are not limited by the 511
# bytes ABL keeps. Format: data, NUL padding to 4, le32 size, le32 byte sum,
# "#BOOTCONFIG\n".
BOOTCONFIG="
# SDX55M without flash (Xiaomi): not the Foxconn module with the same id
kernel.mhi_pci_generic.sdx55_flashless = 1
# room for its RAM dump when it crashes (devcoredump, saved by debug/munchmodem.sh):
# off, the modem never used it (it drops the link instead) and the phone hung
# three times while the modem loaded its images with it (boot70, 80, 86)
# kernel.mhi_pci_generic.sdx55_rddm_mb = 128
"
python3 -I - "$OUT/ramdisk.cpio.gz" "$BOOTCONFIG" <<'EOPY'
import struct, sys
data = sys.argv[2].strip().encode() + b"\n\0"
data += b"\0" * (-len(data) % 4)
with open(sys.argv[1], "ab") as f:
    f.write(data + struct.pack("<II", len(data), sum(data) & 0xffffffff) + b"#BOOTCONFIG\n")
EOPY

mkbootimg --header_version 2 --pagesize 4096 --base 0x80000000 \
	--kernel_offset 0x00008000 --ramdisk_offset 0x01000000 --dtb_offset 0x01f00000 \
	--os_version 17.0.0 --os_patch_level 2026-11 \
	--kernel "$B/Image.gz" --ramdisk "$OUT/ramdisk.cpio.gz" --dtb "$OUT/munch-abl.dtb" \
	--cmdline "$CMDLINE" --output "$OUT/boot-ack.img"
ls -l "$OUT/boot-ack.img"
echo "test (RAM only): fastboot boot $OUT/boot-ack.img"
