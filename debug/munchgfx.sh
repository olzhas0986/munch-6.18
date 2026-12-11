# munchgfx: lay /data/local/tmp/munch-gfx/vendor/<path> over /vendor/<path> by bind mounts.
# Run by init (exec_start, early-boot): after post-fs-data has entered the default
# mount namespace and /data is decrypted, before class hal starts composer/allocator.
# Files replace existing files of /vendor. Directories named in $S/dirs (one relative
# path per line, e.g. lib64/egl) replace the whole /vendor directory, for new files
# such as Mesa's libgallium_dri.so. Directories named in $S/overlays ("<path> <label>" per
# line, e.g. lib64/hw u:object_r:same_process_hal_file:s0) are merged with the /vendor one
# by a read-only overlayfs: our files on top, the vendor ones still there. Files new to
# /vendor take <label>, the others the label of the file they hide. Touch $S/disabled to skip.
export PATH=/system/bin
S=/data/local/tmp/munch-gfx
log() { echo "munchgfx: $*" > /dev/kmsg; }
if [ ! -d $S/vendor ] || [ -e $S/disabled ]; then
	log "nothing to do"
	exit 0
fi
label() { ls -Zd "$1" | cut -d' ' -f1; }
# Work on a copy in tmpfs: the copies get the vendor labels, the files pushed to /data keep
# shell_data_file so that adb shell can still replace them (older runs relabelled /data:
# undo that).
chcon -R u:object_r:shell_data_file:s0 $S
W=/mnt/munchgfx-root
mkdir -p $W
if ! mount -t tmpfs -o mode=0755 munchgfx $W; then
	log "FAILED tmpfs $W"
	exit 0
fi
cp -a $S/vendor $W/vendor
cd $W/vendor
dirs=""
[ -f $S/dirs ] && dirs=$(cat $S/dirs)
for d in $dirs; do
	t=/vendor/$d
	if [ ! -d "$t" ] || [ ! -d "$W/vendor/$d" ]; then
		log "skip dir $t"
		continue
	fi
	# The files take the label the vendor files there have, e.g. same_process_hal_file.
	fl=$(ls -Z "$t" | head -1 | cut -d' ' -f1)
	chcon "$(label "$t")" "$W/vendor/$d"
	chmod 0755 "$W/vendor/$d"
	for f in "$W/vendor/$d"/*; do chcon "$fl" "$f"; chmod 0644 "$f"; done
	if mount -o bind "$W/vendor/$d" "$t"; then
		log "bind dir $t ($fl): $(ls "$t" | tr '\n' ' ')"
	else
		log "FAILED bind dir $t"
	fi
done
overlays=""
[ -f $S/overlays ] && overlays=$(cut -d' ' -f1 $S/overlays)
for d in $overlays; do
	t=/vendor/$d
	nl=$(grep "^$d " $S/overlays | cut -d' ' -f2)
	if [ ! -d "$t" ] || [ ! -d "$W/vendor/$d" ]; then
		log "skip overlay $t"
		continue
	fi
	chcon "$(label "$t")" "$W/vendor/$d"
	chmod 0755 "$W/vendor/$d"
	for f in "$W/vendor/$d"/*; do
		v=$t/${f##*/}
		if [ -e "$v" ]; then
			chcon "$(label "$v")" "$f"
			chmod "$(stat -c %a "$v")" "$f"
		else
			chcon "$nl" "$f"
			chmod 0644 "$f"
		fi
	done
	if mount -t overlay overlay -o "ro,lowerdir=$W/vendor/$d:$t" "$t"; then
		log "overlay $t: $(ls "$W/vendor/$d" | tr '\n' ' ')"
	else
		log "FAILED overlay $t"
	fi
done
find . -type f | while read -r f; do
	f=${f#./}
	for d in $dirs $overlays; do
		case "$f" in "$d"/*) continue 2 ;; esac
	done
	t=/vendor/$f
	if [ ! -f "$t" ]; then
		log "skip $t: not in vendor"
		continue
	fi
	# Give the file the label of the one it replaces, so the HALs may map it.
	chcon "$(label "$t")" "$W/vendor/$f"
	# and its mode: executables in bin/ must keep the x bit.
	chmod "$(stat -c %a "$t")" "$W/vendor/$f"
	if mount -o bind "$W/vendor/$f" "$t"; then
		log "bind $t ($(label "$t"))"
	else
		log "FAILED bind $t"
	fi
done
exit 0
