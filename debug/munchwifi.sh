# munchwifi: give wlan0 (ath11k, built in) the factory MAC address, as cnss-daemon does
# for the downstream qca_cld driver. The QCA6390 reports an all-zero address; the stock
# nv_mac reads the real one from the modem NV and keeps it in /data/vendor/mac_addr/wlan.mac.
# Started by init on post-fs-data (debug/munchlog.rc), before the Wi-Fi HAL brings wlan0 up.
export PATH=/system/bin:/vendor/bin
log() { echo "munchwifi: $*" > /dev/kmsg; }

# One-off: the modem firmware partition (vfat, mounted by the vendor fstab) is root-only, so
# copy what the host needs into /data/local/tmp/munchfw for `adb pull`: the Wi-Fi calibration
# (scripts/wifi-fw.sh) and the SDX55M images (modem bring-up). Read only; nothing is written
# to the partition. Remove /data/local/tmp/munchfw to copy again.
F=/vendor/firmware_mnt/image
D=/data/local/tmp/munchfw
# Our post-fs-data actions run before init.rc creates /data/local/tmp: wait for it.
n=0
while [ ! -d /data/local/tmp ] && [ $n -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
if [ -d $F ] && [ ! -e $D/done ]; then
	mkdir -p $D || log "cannot create $D"
	ls -laR $F > $D/image-ls.txt 2>&1
	for d in qca6390 sdx55m; do
		[ -d $F/$d ] && { cp -r $F/$d $D/ || log "copy of $F/$d failed"; }
	done
	chown -R shell:shell $D
	chmod -R a+rX $D
	touch $D/done
	log "copied $(du -sk $D | cut -f1) KiB of modem firmware to $D"
fi

# Late firmware (scripts/wifi-fw.sh): ath11k's probe at ~2 s fails without firmware (the
# board file is requested after first-stage init has freed the initramfs, so it cannot ride
# in the ramdisk). Add the pushed directory to firmware_class.path and bind the device again.
LF=/data/local/tmp/munch-fw
# Bluetooth firmware, loaded by hci_qca when the HAL opens hci0
mkdir -p $LF/qca
for f in htbtfw20.tlv htnv20.bin; do ln -sfn /vendor/bt_firmware/image/$f $LF/qca/$f; done
P=/sys/module/firmware_class/parameters/path
WDEV=0000:01:00.0
DRV=/sys/bus/pci/drivers/ath11k_pci
if [ -d $LF/ath11k ]; then
	cur=$(cat $P)
	case ",$cur," in
	*",$LF,"*) ;;
	*) echo "${cur:+$cur,}$LF" > $P || log "cannot set $P" ;;
	esac
	log "firmware_class.path=$(cat $P)"
	# hci0 was set up at boot, before its firmware could be found, and the kernel does
	# not let anyone open a controller whose first setup failed: start it over
	BT=/sys/bus/serial/drivers/hci_uart_qca
	if [ -e $BT/serial0-0 ]; then
		echo serial0-0 > $BT/unbind; sleep 1
		echo serial0-0 > $BT/bind; log "hci0 bound again: status $?"
	fi
	# The video codec (built in too) found no venus.mbn at boot (scripts/venus-fw.sh)
	V=/sys/bus/platform/drivers/qcom-venus
	if [ ! -e $V/aa00000.video-codec ] && [ -f $LF/qcom/sm8250/xiaomi/munch/venus.mbn ]; then
		echo aa00000.video-codec > $V/bind; log "venus bound: status $?"
	fi
	if [ -e $DRV/$WDEV ]; then
		log "ath11k already bound to $WDEV"
	else
		t0=$(cat /proc/uptime)
		echo $WDEV > $DRV/bind 2>/dev/null; r=$?
		log "bind $WDEV to ath11k_pci: status $r, $(cat /proc/uptime | cut -d' ' -f1) s (from ${t0%% *})"
	fi
else
	log "no $LF/ath11k: push it with scripts/wifi-fw.sh"
fi

n=0
while [ ! -e /sys/class/net/wlan0 ] && [ $n -lt 150 ]; do sleep 0.1; n=$((n + 1)); done
if [ ! -e /sys/class/net/wlan0 ]; then
	log "no wlan0 after $((n / 10)) s"
	exit 0
fi
log "wlan0 after $((n / 10)) s"
cur=$(cat /sys/class/net/wlan0/address)
M=/data/vendor/mac_addr/wlan.mac
mac=""
if [ -s $M ]; then
	if [ "$(stat -c %s $M)" = 6 ]; then
		hex=$(xxd -p $M)		# 6 raw bytes
	else
		hex=$(tr -cd '0-9a-fA-F' < $M)	# text, with or without separators
	fi
	hex=$(echo "$hex" | tr -d '\n' | tr 'A-F' 'a-f' | cut -c1-12)
	[ ${#hex} = 12 ] && mac=$(echo "$hex" | sed 's/\(..\)/\1:/g;s/:$//')
fi
case "$mac" in
""|00:00:00:00:00:00|ff:ff:ff:ff:ff:ff)
	log "no factory MAC in $M, wlan0 keeps $cur"
	;;
*)
	if ip link set wlan0 address "$mac"; then
		log "wlan0 $mac (factory, from $M; was $cur)"
	else
		log "FAILED to set wlan0 $mac"
	fi
	;;
esac
exit 0
