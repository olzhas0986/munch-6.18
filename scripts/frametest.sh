#!/bin/bash
# Scroll Settings and report frame pacing: present intervals from SurfaceFlinger
# (in vsyncs of the current rate) and the app frame stats of gfxinfo.
# usage: scripts/frametest.sh [label]
set -euo pipefail
label=${1:-run}
pkg=com.android.settings
adb shell input keyevent KEYCODE_WAKEUP
adb shell wm dismiss-keyguard
adb shell settings put system screen_off_timeout 1800000
adb shell am start -W -a android.settings.SETTINGS >/dev/null
sleep 1
adb shell dumpsys window | grep -q "mCurrentFocus=.*com.android.settings" ||
	{ echo "Settings is not in focus" >&2; exit 1; }
layer=$(adb shell dumpsys SurfaceFlinger --list | tr -d '\r' |
	sed -n 's/^RequestedLayerState{\(VRI-com.android.settings[^ ]*#[0-9]*\).*/\1/p' | tail -1)
adb shell dumpsys gfxinfo $pkg reset >/dev/null
adb shell dumpsys SurfaceFlinger --latency-clear >/dev/null
for _ in 1 2 3; do
	adb shell input swipe 540 1900 540 700 250; sleep 0.4
	adb shell input swipe 540 700 540 1900 250; sleep 0.4
done
lat=$(adb shell dumpsys SurfaceFlinger --latency "\"$layer\"" | tr -d '\r')
echo "== $label ($layer)"
python3 -c '
import sys, collections
lines = sys.argv[1].splitlines()
period = int(lines[0])
rows = [list(map(int, l.split())) for l in lines[1:] if len(l.split()) == 3]
pres = [r[1] for r in rows if 0 < r[1] < 1 << 62]
d = [b - a for a, b in zip(pres, pres[1:]) if b - a < 100_000_000]
h = collections.Counter(round(x / period) for x in d)
print("present intervals (vsyncs: count):", dict(sorted(h.items())),
      "| on time %.0f%%" % (100 * h[1] / max(1, len(d))))
' "$lat"
adb shell dumpsys gfxinfo $pkg | tr -d '\r' |
	grep -E "Total frames|Janky frames:|^(50|90|99)th (gpu )?percentile|Frame deadline missed|Slow issue"
