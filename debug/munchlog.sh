# munchlog: log a debug boot of the ACK kernel into /data.
# Read from the DT by /system/bin/sh; the property ends in a NUL byte, so the
# script never returns from its main loop.
export PATH=/system/bin:/system/xbin:/vendor/bin
# Readable by adb shell (uid shell) on the debug boot itself.
umask 022
B=/data/local/tmp/munchlog

# init.rc creates /data/local/tmp after it installs the FBE system DE key.
i=0
until [ -d /data/local/tmp ] && touch /data/local/tmp/.munchlog 2>/dev/null; do
	i=$((i + 1)); [ $i -gt 1200 ] && exit 1; sleep 0.25
done
mkdir -p $B
# The full logging is for hunting hangs: it syncs every 2 s and writes megabytes a minute,
# which warms the phone up and drains the battery. Only on request.
if [ ! -e /data/local/tmp/munchlog.on ]; then
	mkdir -p /data/local/tmp/munch-modem
	echo /data/local/tmp/munch-modem > /dev/munchlog.dir
	if [ -n "$(ls /sys/fs/pstore 2> /dev/null)" ]; then
		mkdir -p $B/pstore-last
		cp /sys/fs/pstore/* $B/pstore-last/
		chmod -R a+rX $B/pstore-last
	fi
	exit 0
fi
n=$(cat $B/last 2>/dev/null); n=$((${n:-0} + 1)); echo $n > $B/last
D=$B/boot$n; mkdir -p $D; chmod 0755 $B $D
echo $D > /dev/munchlog.dir	# this boot's directory, for munchmodem

{ uname -a; cat /proc/cmdline; cat /proc/bootconfig; date; cat /proc/uptime; } > $D/info.txt 2>&1
# Silence daemons that loop for ever without FastRPC (and lineage health): they pushed
# everything else out of the rotation within minutes. The radio buffer gets its own file.
QUIET="sscrpcd:S adsprpcd:S cdsprpcd:S vendor.lineage.health-service.default:S Diag_Lib:S CamX:S"
logcat -b all -v threadtime -v uid -f $D/logcat.txt -r 65536 -n 4 $QUIET &
logcat -b radio -v threadtime -v uid -f $D/radio.txt -r 32768 -n 4 $QUIET &
dmesg -w > $D/dmesg.txt 2>&1 &
# the ramoops of the boot before (a panic or a hang on this kernel)
[ -n "$(ls /sys/fs/pstore 2> /dev/null)" ] && { mkdir -p $D/pstore; cp /sys/fs/pstore/* $D/pstore/; chmod -R a+rX $D/pstore; }

snap() {
	{ echo "== $(cat /proc/uptime)"; getprop; } > $D/getprop.txt 2>&1
	{ echo "== $(cat /proc/uptime)"; ps -A -T -o PID,TID,PPID,USER,STAT,LABEL,CMD,ARGS; } > $D/ps.txt 2>&1
	{
		echo "== $(cat /proc/uptime)"
		echo "-- udc"; ls /sys/class/udc
		echo "-- g1/UDC"; cat /config/usb_gadget/g1/UDC
		echo "-- drm"; ls -l /dev/dri /sys/class/drm
		echo "-- mounts"; cat /proc/mounts
		echo "-- tombstones"; ls -l /data/tombstones
		echo "-- meminfo"; head -5 /proc/meminfo
	} > $D/state.txt 2>&1
}

t=0
while :; do
	# The debug boot ends in a reboot: sync often so nothing stays in the page cache.
	snap
	chmod -R a+rX $D 2>/dev/null
	sync
	sleep 2
	t=$((t + 2))
done
exit 0
