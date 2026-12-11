#!/bin/bash
# Stage the open graphics stack and push it to /data/local/tmp/munch-gfx/vendor on the phone.
# debug/munchgfx.sh bind-mounts every file there over the same path under /vendor on the
# next ACK debug boot. Nothing is written to a partition.
#
#   out/gfx/vendor/firmware/a650_{sqe.fw,gmu.bin}  from linux-firmware-qcom (the vendor SQE
#                                                  0x093 is older than the 0x095 msm needs)
#   out/gfx/vendor/lib64/...                       Mesa, minigbm, drm_hwcomposer (build scripts)
#
# Works against the stock Android (adb as shell) and against the ACK boot.
#   scripts/gfx-push.sh            stage and push
#   scripts/gfx-push.sh --off      leave the vendor files alone on the next boot
#   scripts/gfx-push.sh --on       undo --off
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
G=$ACK/out/gfx
R=/data/local/tmp/munch-gfx

case "${1:-}" in
--off) adb shell "touch $R/disabled"; exit ;;
--on)  adb shell "rm -f $R/disabled"; exit ;;
esac

mkdir -p "$G/vendor/firmware"
for f in a650_sqe.fw a650_gmu.bin; do
	src=/usr/lib/firmware/qcom/$f
	if [ -f "$src.zst" ]; then zstd -qdf "$src.zst" -o "$G/vendor/firmware/$f"
	elif [ -f "$src.xz" ]; then xz -dc "$src.xz" > "$G/vendor/firmware/$f"
	elif [ -f "$src" ]; then cp "$src" "$G/vendor/firmware/$f"
	else echo "missing $src (pacman -S linux-firmware-qcom)" >&2; exit 1
	fi
done

echo "staged:"; (cd "$G/vendor" && find . -type f -printf '  /vendor/%P  %s\n' | sort)
adb shell "rm -rf $R/vendor && mkdir -p $R"
adb push "$G/vendor" "$R/" >/dev/null
for l in dirs overlays; do
	[ -f "$G/$l" ] && adb push "$G/$l" "$R/$l" >/dev/null || adb shell "rm -f $R/$l"
done
# Symlinks (adb push would copy their targets): "<path> <target>" per line in out/gfx/links.
[ -f "$G/links" ] && while read -r l t; do
	adb shell "ln -sf $t $R/vendor/$l" </dev/null
done < "$G/links"
# Pushed from TWRP (root): keep the tree the shell user's, so Android adb can replace it.
adb shell "chown -R 2000:2000 $R 2>/dev/null; true"
adb shell "find $R/vendor -type f | wc -l" | sed 's/^/pushed files: /'
