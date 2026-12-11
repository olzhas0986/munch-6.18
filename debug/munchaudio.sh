# munchaudio: bring up the sound card of the mainline drivers (everything is built in).
# Started by init on post-fs-data (debug/munchlog.rc):
#   1. the audio DSP, from the modem partition (/vendor is not mounted when remoteproc probes);
#   2. the two TFA9874 amplifiers, whose probe failed without their firmware;
#   3. the state of the card, to the kernel log.
# Files for the kernel are pushed by scripts/audio-fw.sh to /data/local/tmp/munch-audio/fw. Touch
# /data/local/tmp/munch-audio/skip to leave the DSP off.
export PATH=/system/bin:/vendor/bin
log() { echo "munchaudio: $*" > /dev/kmsg; }
up() { cut -d' ' -f1 /proc/uptime; }

[ -e /data/local/tmp/munch-audio/skip ] && { log "skipped"; exit 0; }
LF=/data/local/tmp/munch-audio/fw
P=/sys/module/firmware_class/parameters/path
n=0
while [ ! -d /data/local/tmp ] && [ $n -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
# munchwifi adds its directory to the same list: let it finish, two read-modify-writes race.
n=0
while ! grep -q /data/local/tmp/munch-fw $P && [ $n -lt 30 ]; do sleep 0.1; n=$((n + 1)); done
grep -q "$LF" $P || echo "$(cat $P),$LF" > $P || log "cannot set $P"
log "firmware_class.path=$(cat $P)"

rp=""
for r in /sys/class/remoteproc/remoteproc*; do
	[ "$(cat $r/name)" = adsp ] && rp=$r
done
if [ -z "$rp" ]; then
	log "no adsp remoteproc"
	exit 0
fi
if [ "$(cat $rp/state)" != running ]; then
	[ -e /vendor/firmware_mnt/image/adsp.mdt ] || log "no /vendor/firmware_mnt/image/adsp.mdt"
	echo adsp.mdt > $rp/firmware || log "cannot set the adsp firmware"
	log "adsp start at $(up)"
	echo start > $rp/state
	log "adsp start: status $?, state $(cat $rp/state) at $(up)"
fi

DRV=/sys/bus/i2c/drivers/tfa9874
for d in /sys/bus/i2c/devices/*-0034 /sys/bus/i2c/devices/*-0035; do
	[ -e $d ] || continue
	id=${d##*/}
	[ -e $DRV/$id ] && { log "tfa $id already bound"; continue; }
	echo $id > $DRV/bind
	log "tfa $id bind: status $?"
done

n=0
while ! grep -q '\[' /proc/asound/cards 2>/dev/null || ! grep -qi 'poco\|munch\|sm8250' /proc/asound/cards; do
	[ $n -ge 150 ] && break
	sleep 0.1; n=$((n + 1))
done
log "cards after $((n / 10)) s: $(cat /proc/asound/cards | tr '\n' ' ')"
grep -v '^$' /proc/asound/pcm | while read -r l; do log "pcm $l"; done
log "deferred: $(cat /sys/kernel/debug/devices_deferred 2>/dev/null | tr '\n' ' ')"
for l in /sys/class/leds/*torch* /sys/class/leds/*flash*; do
	[ -e $l ] && log "led ${l##*/}: max $(cat $l/max_brightness)"
done
exit 0
