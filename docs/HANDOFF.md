# HANDOFF — the ACK 6.18 port to the POCO F4 (munch): where to continue from

A document for a new chat. Read all of it and **do not redo** what it calls done: everything was
verified on the device. The detailed history (failed hypotheses, old stages) is in
`docs/worklog.md`, read it only when needed. Talk to the user **in Russian**. The user asks for
more loggers and tracing instead of trying hypotheses one by one, and for Kconfig to be left
alone unless needed (it rebuilds the whole kernel).

## Audio and torch (2026-12-11, boot106–110) — WORKING, read together with "NOW"
Verified by the user: speakers (tone and Android), torch. The Dolby DAP from vendor processes the
stream (`DlbDap2Process` in logcat). **Not verified:** microphone (recording), TikTok/long
playback, whether the logcat spam is gone. **Missing:** earpiece route, second microphone,
BT/USB audio, calls.
- Kernel: `q6afe.c` — committed 2026-12-11. Right after start the DSP rejects the LPASS vote
  (0x100f4, error 0x16); 6.18 did not wake the waiter (3 s timeout, va_macro -110, no card) and
  did not keep client_handle. Now the error wakes it and the vote is retried (the 2nd try is
  enough).
- `debug/munchaudio.sh`: the ADSP starts from `/vendor/firmware_mnt/image/adsp.mdt` after the
  mount, then both TFA9874 are bound. Firmware: `scripts/audio-fw.sh` →
  `/data/local/tmp/munch-audio/fw` (`munch-fw/qcom` on the phone belongs to root, do not write
  there).
- HAL: `hal/audio/` (tinyalsa, `audio.primary.kona.so`, 32 bit, own audio policy),
  `hal/torch/` (a camera module with only the flash, instead of CamX); build with
  `scripts/hal-stage-*.sh`, deliver with `scripts/gfx-push.sh`. The camera does not open (it did
  not before either).
- Audio test without root: `setprop debug.munch.audiotest <n>` →
  `/data/local/tmp/munch-audio/test.sh` from a shell with the audio group;
  `scripts/audio-tools.sh` (tinymix/tinyplay).
- Video: software codecs only; screen recording ~3 fps at 1080x2400, ~7 at 720x1600 → venus is
  needed.
- The user suggested KernelSU in our kernel for root — not decided.

**GitHub:** `olzhas0986/kernel_munch-6.18`, branch `android17-6.18` — 143 commits without the
Android shims (user: do not multiply branches; the shims are done in the device/vendor tree).
**Repository of scripts:** `~/ack/release` (kernel series, userspace patches, HALs, scripts).
Branches in `common`: `munch` — the working one (the uncommitted `munchdbg` debugging stays in
the tree), `munch-series` — the same change as a cleaned series of 149 patches,
`backup/munch-20261211` — before the commits.

## NOW (2026-12-10) — read first

**Works on the phone** (boot_completed ~45–60 s): /data decrypted (stock keymaster through
qseecom), open graphics (Mesa freedreno + minigbm + drm_hwcomposer), Rust ashmem, touch, keys,
60/120 Hz (switching without a black screen), brightness without glitches, battery (bq27z561,
qcom_smbx), /sdcard, screenshots, adb without root, **Wi-Fi** (scan, WPA2 connection, DHCP; see
"Wi-Fi" below). Not done: BT, audio, video, sensors, modem, camera.

**CURRENT GOAL — THE MODEM (SDX55M), the goal being working mobile data in Android.** The user
decided (2026-12-10): Wi-Fi is postponed. The state and ALL tests are in "Modem: state and tests"
below. In short: **since boot103 (2026-12-10) mobile data works in Android through the stock
netmgrd/qcrild** (LTE, VALIDATED, speed as on stock ~3–4 Mbit/s at this place, ping in Termux
90–100 ms against 84 on stock). TWO substitutions are needed (done by debug/munchmodem.sh for
now): the netmgrd config (`kfc_mode 0`, `kfc_qmap 0`, `rsc 0`, `rsb 0` in the
**`fusion_sda865_sdx55`** section) and rmnet flags 0x31. Why — "Modem → Results", items 7–9. IMS
is still in skip. Next: make this permanent (not through a debug script), bring IMS back, reboot
of 6.18 (the modem is not reset, see items 4 and 10).
The display is committed, the user considers it "almost stable, time will tell"; virtual planes
are postponed ("I will come back to it"), the rest of the display as complaints arise. After the
modem (the order was): BT → audio → video (venus + open Codec2) → sensors → camera.

**Kernel `~/ack/common`, branch `munch`** (on top of the tag `base-ack`). Last commits:
`90ee51308` ath11k: boottime for beacon/probe resp (without it Android did not see fresh APs) ·
`cea33a587` DSI: do not touch the link clocks when sending commands (the cause of the brightness
glitches) · `83b8f9cfb` drm_panel `.switch_mode` · `3e2e5c3f4` msm: 60↔120 Hz without a modeset ·
`8f2a168c2` panel: switch_mode, 90 Hz removed, backlight mutex ·
`058fb908d` DPU: bandwidth check against the new state (the screen used to hang forever) ·
`f2533929d` panel: long vbp, the frame leaves in ~6 ms (drops at 120 Hz 8% → 1–2%).

**NOT committed in `~/ack/common`:** (1) DTS: `vreg_l16a_3p0` (LDO16 of PMIC A, 3.024–3.304 V,
always-on) — power of the QCA6390 antennas (`vdd-wlan-3antenna` of the stock dtbo); it did not
change the scan, the need is not proven → A/B on RSSI/speed when we return to Wi-Fi.
(2) `dpu_kms.c`: `dpu_use_virtual_planes = true` — an EXPERIMENT, postponed by the user. Enabled
in code because the cmdline is full and `msm.dpu_use_virtual_planes=1` cannot be passed. The
point: of the 8 SSPPs only the 4 VIG can scale/do YUV, the 4 DMA cannot; without virtual planes
every DRM plane is tied to an SSPP, and a scaled layer on a DMA plane fails the test commit (the
layers go to the GPU); with them the kernel picks the SSPP itself. In upstream the mode is new
and optional. All measurements of boot45–46 and the current `out/boot/boot-ack.img` use it. Plan
for when the user returns: A/B with false (6 timestats runs at 120 Hz 5+ min after boot, plus a
scaling/video scenario) → no difference — remove; better — commit with an explanation.

**drm_hwcomposer `~/ack/gfx/drm_hwcomposer`, branch `munch`** (on top of AOSP main 54fc5ed):
`ebd5f99` build without libui/libbase (stable-c IMapper, StableCMapper) · `f9dfbc1`
`vendor.hwc.drm.use_cursor_planes` · `18c9b5f` on a failed test commit widen CLIENT by one layer
from the bottom. `~/ack/gfx/minigbm` — branch `munch` (e660588). `gfx/mesa` — unchanged.
`~/ack` is not a git repository: `debug/*`, `scripts/*`, `configs/*`, `docs/*` live only here.

Verified on boot46 (all without debugging): 0 DSI/DPU/composer errors; timestats while
scrolling: at 120 Hz 4–9 of ~500 missed (janky 24–37) right after boot; after a few minutes, 6
runs in a row: 0–4 of ~500 missed, janky 2–10. In the first minutes after boot the background
work (dexopt etc.) spoils the measurement — measure no sooner than ~5 min after boot_completed
and repeat 3+ times. 60 Hz: 0.

**Display leftovers (not urgent):** virtual planes (above); sepolicy TODO (avc find
mapper/minigbm, default_android_service); `touchfeature` keeps restarting (it is not in VINTF
even on stock).

## Hard rules (do not break)
- Do not install packages yourself — give a list for `pacman`. `sudo` with a password is not
  available.
- Test only with `fastboot boot` (in RAM). **Flash nothing.** Ask before any write to the phone
  (`fastboot flash/erase/set_active`, `dd`, `mkfs`, partitioning). Never touch `xbl*`, `abl*`,
  `persist*`, `modemst*`, `fsg`, `fsc`, `devinfo`, the partition table.
  `boot_*`, `dtbo_*`, `vendor_boot_*`, `vbmeta*` — only with a backup and explicit consent.
- The user allowed running `adb reboot bootloader` + `fastboot boot` of the image
  `~/ack/out/boot/boot-ack.img` on one's own for debugging.
- Do not commit images, dumps, firmware, raw logs, serial numbers/IMEI.
- Commits in the `munch` branch are in English, authored by the owner (git config is already set
  up), **without** co-author/"generated by". Style: as upstream, the body explains the reason.
- Shallow clone only (`--depth=1`).
- Test with the battery above 50% or on a mains charger (the phone discharges on a PC port).

## Goal and path
- Android on the **ACK android17-6.18** kernel
  (https://android.googlesource.com/kernel/common, branch android17-6.18, clone `--depth=1`,
  6.18.39) on the Xiaomi POCO F4 (munch, SM8250).
- The "mainline Android" path: a monolithic kernel (`=y`) + the munch DTS/drivers from
  `~/mainline` (the 7.4 project) + open HALs (Mesa, minigbm, drm_hwcomposer, then tinyalsa,
  btlinux, ath11k), like on the RB5. The stock /vendor is a donor of firmware, calibrations and
  TAs; HALs tied to the downstream kernel ABI are replaced with open ones; shims in the kernel
  only for TZ (qseecom, ICE, ION for keymaster).
- Keep the existing /data (stock keymaster through qseecom) — done.

## Layout and tools
- `~/ack/common` — ACK (branch `munch`; tags `base-ack` = c39c395ee, `base-7.4`).
- `~/ack/munch-7.4` — worktree: the exact 7.4 kernel of munch (reference for comparing code).
- `~/mainline` — the 7.4 project (`kernel/patches`, `scripts/add-dtbo-sink.py`, AGENTS.md).
- `~/gki` — the 5.15 port (reference for the Android glue), `~/gki/crdroid/vfs` — unpacked
  vendor.
- `scripts/build.sh` — kernel (`LLVM=1`, ccache, rustc 1.91.1 through rustup), O=`out/munch`. If
  `.config` exists, the configs are not merged: new options go into `configs/munch-extra.config`
  **and** `common/scripts/config --file out/munch/.config ...`. Builds without warnings (-Werror).
- `scripts/mkboot.sh` — boot.img v2 `out/boot/boot-ack.img` (DTB `soc@0`→`soc`, dtbo labels,
  ramdisk + debug ramdisk, Wi-Fi firmware from `out/ramdisk-fw` if the directory exists).
  **ABL cuts the cmdline at 511 bytes and it is almost full (457)** — mkboot fails when it is
  exceeded; new kernel parameters cannot be passed that way (change the defaults in code or free
  room).
- Graphics: `scripts/gfx-stage-{mesa,gbm,hwc}.sh` → `out/gfx`; `scripts/gfx-push.sh` uploads to
  `/data/local/tmp/munch-gfx` (`--off/--on`); applied **only at boot** (munchgfx on early-boot)
  → after a push a reboot into our image is needed.
- `scripts/frametest.sh [label]` — scrolls Settings + presentation intervals (SF --latency) +
  gfxinfo. Noisy (~60 intervals); for comparison SF timestats is better:
  `dumpsys SurfaceFlinger --timestats -clear -enable` → test → `--timestats -dump`
  (missedFrames, clientCompositionFrames, jank) → `-disable`. The script unlocks the screen and
  sets a 30 min screen timeout.
- Documents: `docs/worklog.md` (history), `docs/encryption.md`, `docs/vendor-audit.md` (HALs and
  verdicts). Device logs: `logs/device/bootN/`.

## Debugging on the phone (without root)
- Cycle: `adb reboot bootloader` → `fastboot boot out/boot/boot-ack.img` (~28 s) → wait for
  `sys.boot_completed` (~60 s). If our kernel crashes, ABL loads stock (4.19, KernelSU, has su).
- **munchlog** (`debug/munchlog.rc/.sh`, they live in the DTB, cmdline
  `androidboot.init_rc=...`): everything goes to `/data/local/tmp/munchlog/bootN/` (dmesg.txt,
  logcat.txt, getprop, ps…; sync every 2 s). N is the largest number. The file lags by ~2 s —
  count events after a pause.
- `adb logcat` is almost useless: within minutes the main buffer is pushed out by `sscrpcd`
  spam. Look for service logs (e.g. `drmhwc`) in the munchlog `logcat.txt`.
- `adb shell dmesg` works only ~30 s after start; later use the munchlog dmesg.txt.
- pstore console-ramoops is cut off at ~8.7 s — useless for late events.
- DT rc files installed by mkboot: `munchhwc.rc` (graphics: VINTF substitutions for
  composer3/allocator/mapper, `vendor.hwc.drm.device=/dev/dri/card1`, cursor planes, allocator
  after munchgfx), `munchvendor.rc` (stops dead vendor services: per_mgr, qrtr-ns,
  display-color, camera-provider, feature_enabler_client, msm_irqbalance, dolbycodec2…; init
  does not allow `override` from a DT rc), `munchlog.rc` (hides lineage health and the QTI/Dolby
  Codec2 from VINTF — otherwise system_server and /sdcard hang), `munchwifi.sh` (MAC for wlan0).
- GPU frequency A/B without root: `adb shell setprop debug.munch.gpu_min <Hz>` (trigger in
  munchlog.rc).
- Pitfalls: `dsi_err_worker` is rate limited — do not count lines; `pkill -f <script>` kills the
  command itself too; the screen turns off on timeout and the test then runs on the lock screen
  (check mCurrentFocus).

## Display: how it works and why (do not rediscover)
- Chain: SF (RenderEngine on Mesa freedreno) → drm_hwcomposer (at the path of the QTI
  composer-service, bound by munchgfx) → msm DPU → DSI (cmd mode, DSC) → L11R panel. Buffers are
  minigbm (AIDL V2 allocator + stable-c mapper `mapper.minigbm.so`,
  `ro.hardware.gralloc=minigbm_msm`). STL is ndk1, static: do not use the C++ API of the platform
  libbase/libutils (different ABI).
- **Panel (timings):** in cmd mode the frame leaves at the line rate of the mode (vdisplay out of
  the vtotal lines of the period), and the next kick is possible only after pp_done. With
  vtotal≈vdisplay the transfer took 7.4 of 8.33 ms, leaving <1 ms to commit → drops at 120 Hz.
  Hence the long vbp (the panel does not see it): vtotal 3200 → transfer 5.55 ms; HFP 96 keeps
  the link at ~1088 Mbit/s (stock 1100); `vtotal·1080·120·1.05` must be ≤ 460 MHz (MDP clock).
  60 Hz = the same pclk, vtotal ×2 (switching without a modeset needs an equal pclk). Result
  (timestats, 120 Hz): drops 8% → 1%.
- **Brightness glitches:** `msm_dsi_host_xfer_prepare/restore` toggled the link clocks for every
  command; disable dropped the OPP vote → the next set_rate reprogrammed the PLL in the middle
  of a frame → HS FIFO underflow on all lanes. Fixed (cea33a587). Frame↔command arbitration and
  LP backlight are not needed.
- **DPU bandwidth check** looked at the already applied state → a configuration above 16.6 GB/s
  passed, and then all commits failed with -E2BIG (the screen froze, SF BAD_DISPLAY). Fixed
  (058fb908d); 7.4 has the bug too.
- **Planes:** DPU gives every CRTC (DSI, DP) primary + cursor; drm_hwcomposer without
  `use_cursor_planes` saw 5 of 8. With the long vbp the prefill does not inflate the bandwidth,
  7 full screen layers pass, GPU composition almost vanished (client 503/505 → 1/506).
- The present fence signals at kickoff (dpu_crtc complete_flip from rd_ptr); drm_hwcomposer
  commits non-blocking but waits for the fence of the previous frame before committing.
- The GPU frequency (simple_ondemand, 305–670 MHz) hardly affects smoothness.
- Other things already done: ABL overlays replaced the root compatible (93d2907e2), refgen/reset
  of MDSS (52118b36d), dispcc does not keep the bootloader's clocks (d7deda9bc), backlight
  `panel0-backlight` (e8cc1a077), a650_sqe/gmu firmware from linux-firmware (gfx-push), zap from
  vendor.

## Other subsystems
- **Storage/encryption:** `/dev/qseecom` (`qcom_qseecom_compat.c`), `/dev/ion`
  (`ion_compat.c`), UFS query ioctl; ICE with TZ-wrapped keys; FBE `wrappedkey_v0`. cmdline:
  `qcom_ice.use_wrapped_keys=1`, `qcom_scm.qseecom_allow_rpmb=1` (agreed),
  `firmware_class.path=/vendor/firmware_mnt/image,/vendor/firmware`. netd — through
  `ro.bpf.kver_override`.
- **adb:** UDC `a600000.dwc3` (the node is renamed in mkboot.sh), `CONFIG_USB_MASS_STORAGE` off.
- **Battery:** bq27z561 works, qcom_smbx (SMB5) is found by healthd. lineage health is hidden
  from VINTF (waits for downstream sysfs). init.mi_thermald waits 5 s for `usb/type`.
- **Wi-Fi (works; the user will return to it later).** Verified on boot54: scan, autoconnect to
  a WPA2 AP (Redmi Note 13), DHCP, the gateway answers ping, 11n 72 Mbit/s, RSSI −30. Internet
  not verified (the AP itself had none — not our problem). How it works:
  - ath11k is built in; the probe at ~2 s fails **on purpose** (-110, no amss.bin): ath11k asks
    for board-2.bin after QMI (~2.5 s), when the initramfs is already freed by switch_root → it
    cannot go into the ramdisk.
  - Firmware: `scripts/wifi-fw.sh` → `out/kernel-fw/ath11k/QCA6390/hw2.0` (amss/m3 from
    linux-firmware, board-2.bin from the stock `bd_l11rgl.elf`) → push to
    `/data/local/tmp/munch-fw`.
  - `debug/munchwifi.sh` (root, post-fs-data): appends `/data/local/tmp/munch-fw` to
    `/sys/module/firmware_class/parameters/path` (0644, up to 10 paths), `bind` 0000:01:00.0 →
    ath11k_pci, waits for wlan0, sets the factory MAC from `/data/vendor/mac_addr/wlan.mac`. Also
    copies once `image/{qca6390,sdx55m}` of the modem partition to `/data/local/tmp/munchfw`
    (shell cannot read it) → on the host `out/modemfw/` (the SDX55M firmware is already there; do
    not commit).
  - The QTI Wi-Fi HAL is off: it needs `/dev/wlan` (init creates an empty file) and then crashes
    (UBSan abort in libwifi-hal `derive_bridge_ap_support` on ath11k; no cld80211) →
    `android.hardware.wifi-service.xml` is hidden from VINTF (munchlog.rc), the service is
    stopped (munchvendor.rc). The framework works through wificond + the stock wpa_supplicant
    (without the vendor HAL: no RTT/NAN/STA+AP concurrency; hotspot not verified).
  - Debugging without root: `debug/nlscan.c` (NDK static,
    `/data/local/tmp/nlscan scan|chans|reg`) — the raw BSS cache of the kernel, channels,
    regdomain. Compare with `cmd wifi list-scan-results`.
  - Wi-Fi leftovers: internet through a real AP; 5 GHz (the channels exist, country KZ/CN from
    the framework, `cfg80211: failed to load regulatory.db`); L16 A/B; `cmd wifi` prints a UTF-8
    SSID as empty (check in the UI); BT (hci_qca, UART6) not started; the stock cnss-daemon is
    still running (not needed).
- **Resets at ~8 s (boot49 hang of CPUs 1,2,5,6,7; boot52 reset):** both in the window where
  qseecom_compat loads TAs (mlipay/soter64/eseservice/cmnlib64; loads OK at times, -22 at
  others). Looks like the old "sudden resets", not Wi-Fi. Proposed to the user: stop
  mlipay/soter/eseservice (they are D in vendor-audit) or add logs to qseecom_compat — no answer
  yet.
- **Video:** venus waits for `qcom/sm8250/xiaomi/munch/venus.mbn`; the QTI/Dolby Codec2 are
  hidden (without that MediaCodecList hung). **Camera:** camss -22 (C-PHY patches postponed),
  CamX crashes (expected).
- **Modem (CURRENT GOAL):** see "Modem: state and tests".
- **Sudden resets** (earlier): PS_HOLD without a panic; most likely a battery sag when charging
  from a PC.

## Modem: state and tests (2026-12-10, boot55–100)

### How it is set up now
- SDX55M without flash on PCIe RC2 (`0002:01:00.0`, `17cb:0306`, Gen3 x2). `mhi_pci_generic` is
  built in, `sdx55_flashless=1` is passed through **bootconfig**
  (`kernel.mhi_pci_generic.sdx55_flashless = 1`, scripts/mkboot.sh appends it to the initrd; the
  cmdline is full). The probe at ~1.2 s fails without sbl1.mbn and does not touch the modem.
- `debug/munchmodem.sh` (init, post-fs-data, root, `u:r:shell`): firmware_class.path, bind of the
  device, `sdx55-boot` (Sahara: 12 images + NV `mdm1m9kefs*` **read only**, EFS syncs to tmpfs
  `/dev/munchmodem`), waits for mhi_efs, `sdx55-qmi online`, DPM open port, rename of
  `mhi_hwip0` → `rmnet_mhi0` (the name netmgrd expects), ftrace (mhi + our `qrtr_pkt` with a hex
  payload up to 160 bytes) into `$LD/modem-trace.txt`, periodic copies of net.txt / data
  netmgr+dataqti. The downstream stock modem services (mdm_helper, ESOC, IPA, qrtr-ns…) are
  stopped.
- Knobs are files in `/data/local/tmp/munch-modem/` (on the phone, read by the script):
  `skip` (services to keep stopped), `hold`, `noconnect` (do not bring up our session),
  `nodpm`, `norename`, `wda-early` (WDA 0x20 TLV right after online), `wda` / `wda-extra`
  (redefine after netmgrd), `rmnetflags` (flags for all netmgrd rmnet links), `links` (create
  rmnet_data0..7 ourselves), `lateonline` (online only after the redefinition),
  `netmgr_config.xml` (bind mount over `/vendor/etc/data/netmgr_config.xml`), `prereset` (reset
  the port before bind — DANGEROUS, see boot93).
- Userspace (scripts/modem-build.sh, NDK static, sources `~/mainline/modem/`): `sdx55-boot`,
  `sdx55-qmi` (online/network/raw/connect -a APN -m MUX -H hook), `rmnetctl` (new, netlink:
  `add PARENT NAME MUX [FLAGS]`, `flags NAME MUX FLAGS`, `show`; always sets
  IFLA_RMNET_MUX_ID — the kernel rejects changelink without it). Android `ip` does not know
  mux_id → hence rmnetctl.
- Test cycle (the host gets internet from the phone on 4.19): run6.sh in the scratchpad — if the
  phone is on 6.18, **first through stock 4.19** (see "dump in SBL"), then
  `adb reboot bootloader` + `fastboot boot`, every 20 s /proc/net/dev, IP of rmnet_data0, ping,
  `sdx55-qmi network`, at the end it fetches the boot directory and does `adb reboot`. The user
  watches the network icon ("!" = no validated internet). Stock 4.19 has su — for reading only
  (read the 6.18 ramoops there after hangs).

### Not committed (kernel `~/ack/common`)
- `drivers/bus/mhi/host/pci_generic.c`: flashless — firmware preload, RDDM parameter
  `sdx55_rddm_mb` + devcoredump work, status_cb logging.
- `drivers/bus/mhi/host/boot.c`: `seg_len ?: SZ_512K`.
- `net/qrtr/af_qrtr.c` + `include/trace/events/qrtr.h`: trace event `qrtr_pkt` (type,
  nodes/ports, QMI type/txn/msg, hex payload ≤160).
- (`net/qrtr/ns.c`: DEL_SERVER on del_client was tried — did not help, reverted.)
- The RDDM buffer (128 MiB) is off in bootconfig: the phone hung 3 times while loading images
  (boot70, 80, 86), the modem never used the buffer.

### QMI (node 3, ports change from boot to boot — look at qrtr_ns in the trace)
WDS svc 1, WDA svc 0x1a, DPM svc 0x2f, QOS, DFC svc 0x30, NAS, DMS. A working session of our
own (as in 7.4): DPM open port `11:01 03000000 04000000 65000000 64000000` (ep PCIe 3/iface 4,
HW channels 101/100); WDA 0x20 `11:02000000 12:05000000 13:05000000 15:20000000 16:007c0000
17:0300000004000000 1a:00` (raw IP, QMAP v1 both ways, DL 32 packets/0x7c00, no flow control);
WDS bind mux 0xa2, start network 0x20; rmnet link mux 8 flags 0x1 + policy route (table 1008,
pref 100/101).

netmgrd (config `fusion4_5_pcie`): WDA 0x20 `11:02 12/13:09 (QMAPv5) 15:1f 16:b47b 17:ep3/4
19:0 1a:01 (flowctl) 1b:20 1c:00400000 (UL aggregation) 1d:0101`; WDA 0x2b, 0x21, 0x30
(`10:01` — in-band FC, cannot be redefined to 0: the answer is still 01); QOS bind
(0x2b/0x2a/0x2f/0x2d) for every mux; DFC 0x21 bind (mux 1–6, 0x12–0x15) + 0x03/0x33/0x36; WDS
0x4d/0xaf/0x8d/0xfff2; links rmnet_data0-5 (mux 1–6) and r_rmnet_data0-3 (mux 18–21), flags
0xb4000071 (or 0x1).
**Substituting netmgr_config.xml (`wda_data_format_enabled 0`) does NOT work:** the bind mount
takes (label vendor_configs_file), but netmgrd still sends its WDA 0x20 with QMAPv5 (boot100) —
it reads another config/section or a default value. QMAPv5 is not set by properties.
**Solution (item 7):** the wrong section was edited — netmgrd reads `fusion_sda865_sdx55`.
Without netmgrd qcrild answers SETUP_DATA_CALL at once with `OEM_DCFAILCAUSE_4` (boot98) →
netmgrd is needed.

### Results (what is proven)
1. **Kernel/MHI/rmnet are fine.** Only our stack (all stock data services in skip): boot79 —
   ping of DNS and 8.8.8.8 with 0% loss through wwan8; boot89 — session 1 ping 6/6, clean stop,
   session 2 ping 4/4, the modem alive.
2. **With the stock stack DL is dead.** The Android call succeeds, rmnet_data0 gets an IP, UL
   leaves (rmnet_mhi0 TX grows), but DL = 0 already at the MHI level: 127 buffers of ch101 are
   queued at start and not one came back (boot96, 100). Tried, all "!":
   - netmgrd's format as is: rmnet egress drops packets (rmnet_data0 TX 105 → rmnet_mhi0 TX 9);
   - WDA → plain QMAP after netmgrd: UL passes (46/42), DL 0;
   - + 0x2b 12:00, 0x30 10:0, flowctl 0, flags 0x1 (boot87): 2 DL packets came and were dropped;
   - netmgr_config with WDA off + our format beforehand + flags 0x1 (boot90): DL 0 (netmgrd
     still set its own format);
   - netmgrd format (QMAPv5) + rmnet flags 0x31 (v5 csum) (boot91): DL 0;
   - modem online only after the format redefinition, RIL later (lateonline, boot94, 96): DL 0;
   - **our session on mux 8 next to netmgrd (boot100): connected, IP, but ping 0/18, RX 0** —
     netmgrd breaks the DL of the whole modem, not only of its own muxes.
3. **Modem crashes** (PCIe Surprise Down, no RDDM) ~12–16 s after a second call start/drop with
   the stock stack alive: IMS start network (boot66, 72, 73), mobile data toggle (boot88: start
   network 68.4 s without an answer → crash at 80.1 s), the network tore down our extra session
   (boot75, 77). Without IMS (skip imsqmidaemon/imsdatadaemon/ims_rtp_daemon) the stock stack
   survives (boot71, 81, 83, 87). Skipping only atfwd — crashes (72); DPM open does not help
   (73).
4. **"The modem offers a RAM dump in SBL instead of loading"** (boot76, 80, 85, 92, 95, 99):
   Sahara RESET is ignored, the modem hangs in SBL. The cause — 6.18 → bootloader → 6.18 in a
   row: the modem is not reset. DMS "shutting down" (`raw 2 0x2e 01:05`, plus `on shutdown` in
   munchlog.rc) before the reboot does NOT help (boot99). Going through stock 4.19 always helps
   (run6.sh does that). Root port reset (`reset_subordinate` ×2) before bind: the link did not
   come back, the phone hung (boot93) → only with `prereset`. The dump could be taken — it would
   give the cause of the crash in SBL.
5. **Early phone hangs** ~7–8.5 s while loading the modem images/starting the GPU (boot70, 80,
   86, 97; read ramoops on 4.19 with su): in boot97 `pdp.mbn` (8 KB) took 3.1 s to load, cut off
   at 8.4 s. Repeating the same boot passes. Cause not found.
6. False leads: "State: M3_FAST" in the trace on ch100 is a DB_MODE event (code 6), not M3.
   ICCIDs are private: a copy of radio is on the phone,
   `/data/local/tmp/munchlog/boot68/vendor-data/radio` (root, not pulled to the host);
   munchmodem no longer copies radio.
7. **Why DL was dead: coalescing (RSC).** netmgrd reads the `fusion_sda865_sdx55` section (not
   `fusion4_5_pcie` — that is why the substitution in boot100 "did not work"), which has `rsc 1`,
   `rsb 1` → TLV `1d:0101` in WDA 0x20 (tcp/udp coalescing; netmgrd string "fc=%d, tcp_coal=%d,
   udp_coal=%d"). The modem then sends DL to MHI channel **104 `IP_HW0_RSC`** (stock DT, event
   ring 8 shared with ch101; the stock mhi_netdev rsc-child), which upstream `mhi_pci_generic`
   does not have. `rsc 0`/`rsb 0` → 1d goes away.
8. **Why UL stalled after ~9–13 packets: in-band flow control (DFC through QMAP).**
   `kfc_mode 4` + `kfc_qmap 1` → WDA 0x2b `12:01` and 0x30 `10:01`; the modem expects a DFC
   client from the kernel (4.19: `qmi_rmnet.c` NLMSG_CLIENT_SETUP → `dfc_qmap.c`, QMAP
   DFC_CONFIG/IND/QUERY/END_MARKER over the `RMNET_CTL` channel / `rmnet_ctl_mhi.c`). 6.18 has
   none. boot102 (rsc 0, kfc as on stock): the call exists, DL 0, UL stalled. boot103 (the same
   + 0x2b `12:00` and WDA `1a:00 1d:0000` by hand before the call) — internet works. boot104
   (`kfc_mode 0`, `kfc_qmap 0`, no manual WDA) — internet works; netmgrd does not send 0x2b,
   0x30 is `10:00`, the ordinary QMAP flowctl `1a:01` stays and does no harm.
   (svc 0x30 in the trace is DFS, Data Filter Service, not DFC; DFC is svc 0x4E, bound by the
   4.19 kernel.)
9. **rmnet flags: the 4.19 layout ≠ upstream.** 4.19: bit4 INGRESS_COALESCE, bit5
   INGRESS_CKSUMV5, bit6 EGRESS_CKSUMV5, bit26 PS_NOTIF, 27 INGRESS_FORMAT_PS, 28
   EGRESS_PRIORITY, 29 DL_MARKER_V2, 31 EGRESS_AGG. Upstream: bit4 INGRESS_MAP_CKSUMV5, bit5
   EGRESS_MAP_CKSUMV5, nothing above bit 5 (stored without a check). With rsc 1 netmgrd sets
   0xb4000071 — it worked by chance (bit4 "coalescing" = upstream ingress csum v5); with rsc 0
   it sets **0xb4000061** → upstream does not strip the v5 csum header, all DL is dropped
   (boot105: rmnet_data0 rx 171, rx_dropped 171, ping 0/20). The `rmnetflags` = `31` knob fixes
   it. Options for a permanent solution: translate the 4.19 layout → upstream in rmnet (the sign
   is bits ≥6, which upstream never has) or set the flags from init after netmgrd.
10. Reboot of 6.18 (boot102 → TWRP): on shutdown `mhi mhi1: Device failed to clear MHI Reset`,
    AER CmpltTO/SDES, "Reboot monitor … forced reboot", ABL went to TWRP; then on stock
    `mdm-4x esoc0: booting failed` until the power key was held (cold reset). Stock resets the
    modem through SPMI — the PON of the modem PMIC PMX55 (SID 8, `power-on@800` with
    `qcom,modem-reset`): `0x863=0`, `0x862=type` (1 warm, 4 shutdown, 7 hard), `0x863=0x80`,
    `0x864=0xA5` (`qpnp_pon_modem_pwr_off`, `esoc-mdm-pon.c` sdx55m_toggle_soft_reset). Our
    kernel does not have this — a candidate cure for "dump in SBL" (item 4) and the hung reboot.
    The user: "mobile data first", i.e. later.
11. Early reset of boot101 (ramoops up to 8.404 s, right after hyp.mbn, PON: cold / PS_HOLD,
    no panic) — like boot97. A debug image was built to catch it (DO NOT commit, marked
    `munchdbg`): `drivers/soc/qcom/munch_hb.c` (CPU heartbeat every 50 ms, printed every 100 ms
    up to 40 s), `qcom_scm-smc.c` (`munchscm>`/`munchscm<` around SMC), `pci_generic.c`
    (`munchmmio>`/`<` register reads up to 40 s), `sdx55-boot` ("image N requested"). boot102–105
    with it had no reset. Logs of boot102–105: `logs/device/munchlog/`, shutdown ramoops of
    boot102 — `logs/device/boot102-shutdown-console-ramoops.txt`.

### What next (ideas in order)
1. Make the working scheme permanent (now — the knobs `netmgr_config.xml` + `rmnetflags` in
   debug/munchmodem.sh): (a) flags — translate the 4.19 layout → upstream in the rmnet driver or
   from init; (b) netmgrd config — bind mount from our rc in the boot image (vendor stays
   untouched). In the future, "the honest way": channel 104 + coalescing and a DFC client
   (rmnet_ctl) in the kernel — then the stock config works as is.
2. Bring IMS back (remove ims* from skip) and check whether the modem still crashes (the crashes
   of item 3 happened with DL/coalescing dead).
3. Modem reset through the PMX55 PON (item 10) — against "dump in SBL" and the hung reboot.
4. Early resets (items 5, 11) — catch them with the debug image.

## Useful facts
- ABL takes the DTB from boot.img v2; it needs `qcom,msm-id <0x164 0x20001>`,
  `qcom,board-id <0x32 0>`, 133 dtbo labels; `androidboot.boot_devices=soc/1d84000.ufshc` → the
  node must be `soc`.
- ACK `firmware_class.path` takes comma separated paths.
- The keymaster TA is loaded by ABL; our driver loads cmnlib/cmnlib64 from
  `/vendor/firmware_mnt/image`.
- drm_hwcomposer: `-DANDROID` is set in `gfx/hwc/meson.build`, ALOG goes to liblog.

## Vibration (2026-12-11, boot111–118) — works
- Xiaomi's driver (`munch-s-oss`, `aw86927_haptic`), ported into
  `drivers/input/misc/awinic-haptic/`; the DT node with the values of the stock `dtbo.img`. The
  HAL is the stock QTI one from `/vendor`, unchanged. The resonance on this phone is 174.2 Hz, as
  on stock. Verified by touch by the user.
- Pushed to `android17-6.18` (043eef903). The upstream `INPUT_AW86927` is off.
- `hal/vibrator/` and `scripts/hal-stage-vibrator.sh` — the old homemade HAL, **do not run**
  (it would shadow the stock one).
- KernelSU (KOWX712, `drivers/kernelsu`, v32794) in the working tree of `common/`, the kernel
  boots; **not committed**: root in an app not yet confirmed by the user.
- The AOSP device tree (branches `6.18-test`) — postponed by the user. Screen colour: **stock
  4.19 applies no hardware calibration** (all DSPP/SSPP blobs are empty, `debug/drmdump.c`), the
  reference is in `logs/color/stock/`; the same must be captured on our kernel and compared.

## Modem and colours (2026-12-11 evening, boot119–121)
- Colour: the cause — `dpu_crtc.c` lost the sign of negative CTM coefficients (fixed, not
  committed); stock applies no matrix, so `munchvendor.rc` sets SF saturation 1.0 after boot
  (`service call SurfaceFlinger 1022 f 1.0`). The user: "better now".
- The user's priority now: work and stability as on 4.19, code cleanliness comes second.
- IMS: the `skip` list on the phone is emptied (copy `skip.noims`), VoLTE on SIM1 registers, the
  modem did not crash (checked for minutes, not after a reboot).
- Calls: CS-Voice, `set_mode`, mute and Earpiece in the policy added to the HAL (`hal/audio`).
  Waits for a test with a live call; call audio did not work in 7.4 either. The earpiece speaker
  is not separated (both TFAs play).

## Modem postponed by the user (2026-12-11, ~17:50)
- A call with CS-Voice open brought the modem down (PCIe Surprise Down 7 s after
  `q6voice start`), there was no sound. Log: `logs/device/call1/`. Call audio in the HAL is now
  **off**, enabled with `setprop vendor.munch.voice 1`. Not verified: whether the modem survives
  a VoLTE call without voice.
- Next, at the user's request: BT, NFC, fingerprint and the other chips of the F4 DTB.

## Chips (2026-12-11 ~18:10, boot after the modem) — not committed
- NFC: `drivers/nfc/nq-nci` (from Xiaomi, write retries as in kernel_xiaomi_sm8250-n0k 20cc4ed),
  DT i2c1 0x28 — `mState=on`. IR: `ir-spi-led` on spi2 — `/dev/lirc0`, HAL running. Both wait for
  the user's check.
- Bluetooth — turns on: `mkboot.sh` fixes the `aliases` paths (soc@0→soc), `hal/bluetooth` (AIDL
  over the HCI user channel, address from `/data/vendor/mac_addr/bt.mac`), `munchwifi.sh` rebinds
  hci0 after the firmware, `munchhwc.rc` declares the HAL instead of the mlipay fragment, mlipayd
  stopped. Not yet checked after a full reboot.
- drm_hwcomposer: flattening disabled (the screen "turned whiter" when not touched — a
  hypothesis, waits for a check).
- DC dimming (`dpu_dc_dim.c`, sysfs `dimlayer_exposure` at the stock path, XiaomiParts toggle):
  built, in the image, **never run on the phone**.
- The modem trace is now only on `/data/local/tmp/munch-modem/trace`. Battery: the modem's PCIe
  link does not sleep (`link_on`) — not fixed.
- (18:20) BT works, confirmed by the user: address = stock (`/data/vendor/bluetooth/bdaddr`, put
  there by hand; the `bt.mac` of `nv_mac` is zeros), A2DP through `audio.bluetooth.default`,
  offload off.
- (18:20) Modem sleep: `0002:01:00.0` has `power/control=on` (the PCI default). Set to `auto`
  **live only** — it goes to D3hot and back, the network survives; not put into the scripts until
  stability is verified. Stock: `mhi_qcom.c`, autosuspend 250 ms + link off
  (`mhi_arch_link_suspend`). System suspend with USB unplugged not yet checked.
- (18:25) Pushed to `android17-6.18` (f6ee8e404): CTM sign, DC dimming (confirmed by the user),
  KernelSU. Not committed: NFC (`drivers/nfc/nq-nci` + DT, check later; on a mistake the user
  allowed rewriting what was pushed with a force push), IR (DT), debugging. `hal/`, `debug/`,
  `scripts/` (including all of Bluetooth and audio) — a copy is in `release/`, which is GitHub
  `olzhas0986/munch-6.18` (branch `main`). Copy there replacing `/home/...` paths with `$ACK`,
  then commit and push. The documents in that repository are in English.
- (18:35) Sleep test with USB unplugged: with `auto` the modem was suspended 650 of ~720 s. The
  **phone itself never suspends**: 19 failures of 19, `suspend_late`, "Pending Wakeup Sources:
  NETLINK" (an EPOLLWAKEUP holder not found yet). Battery at 11% and discharging on a PC port.
- (18:42) Heating: caused by our debugging (munchlog: `sync` every 2 s and the whole logcat to
  flash; the modem script loop twice a second; `vendor.lineage_health` logging ~400 lines/s).
  Now: munchlog only with `/data/local/tmp/munchlog.on`, the loop naps 30 s, the service is
  stopped; sensor_location of the fingerprint set to `local:0`. Screen off: CPUs 97-100% idle,
  but the battery current is still about -260 mA on a PC port: no system suspend (NETLINK), no
  cluster/CX power collapse (`qcom_stats` aosd/cxsd = 0). 8.6 GB of old logs are on the phone
  in `/data/local/tmp/munchlog` (deleting them awaits the user's consent).
- (charging, measured over wireless adb, log `logs/device/charge/mon1.txt`): a wall charger is
  detected as DCP and raised by QC to 8.4 V / 1.48 A, 1.7-2.1 A into the battery at 9-13%, about
  1% a minute, battery 34.5 C, one 5 s "Not charging" blip. A PC port: 250 mA input, the phone
  discharges. No PD above 5 V and no charge pumps (stock fast charging is not ported).
- Fast charging, the user chose a real port, step by step. Step 0 done: the pump of this unit is
  an LN8000 (`i2c15` 0x51, id 0x42; nothing at 0x66; the slave on se11 not probed yet). ADC read
  by i2cget matches reality (standby, VBUS 8.5 V, VBAT 4.14 V, die 41 C). Stock sources:
  `refs/n0k-4.19` (`drivers/power/supply/ti/ln8000_charger_munch.c`, `pd_policy_manager_munch.c`).
  Step 1 (in the image, not booted): PD on, 5 V only, to read the charger's PDOs in
  `/sys/kernel/debug/usb/tcpm-*/log`. Next: PD 9 V, pump with PPS at low current, then raise.
  Step 1 booted: on the user's wall charger tcpm logs no PD message at all (rx=0 tx=0), only
  Type-C Rp 1.5 A, and qcom_smbx raises it by QC to 8.5 V. Charger model and cable to be asked
  before deciding between PD PPS and the stock QC3 pump path (`ti/cp_qc30_munch.c`).
  The user has no original 6 A cable. Stock 4.19 with this charger and cable: HVDCP_3, no PD, pump
  off, 4.53 V x 2.47 A = 11.2 W in, 2.18 A into the battery (same as ours). Image of 19:12 (not
  booted): QC input 1.5 -> 2.0 A, DCP 1.5 -> 1.6 A, float 4.40 -> 4.45 V. Pump port needs the
  original cable or a PD PPS charger with a C-C cable.
- Venus / screen recording (started): the driver is built in and the DT node is on, but the
  firmware was missing (-2). `scripts/venus-fw.sh` stages the stock image and pushed it.
  First try the bind by hand after boot (aa00000.video-codec to qcom-venus), then add it to
  `debug/munchwifi.sh`. Userspace is separate: vendor codecs talk msm_vidc, not V4L2 venus;
  check first which encoder screen recording picks and why it fails.
  19:17: charging verified (2.0 A x 8.5 V in, 2.6 A into the battery at 30 %, 35.6 C). Venus bind
  by hand works (video0 encoder, video1 decoder, no errors); added to munchwifi.sh, image rebuilt.
  screenrecord with the screen dozing fails with UNASSIGNED_LAYER_STACK, to be rerun unlocked.
- Screen recording fixed (19:25, checked with screenrecord; the status bar one to be confirmed):
  (1) mediaserver is 32-bit and had no mapper.minigbm.so: it aborted, files of 405283 bytes.
  `gfx-stage-gbm.sh` now builds the 32-bit one too (gfx/build/gbm32, devlibs32, sysroot32).
  (2) ~3 fps at 1080p: every buffer was write-combined and the software encoder reads them.
  gfx/minigbm/msm.c now gives SW_READ_OFTEN non-scanout buffers MSM_BO_CACHED_COHERENT
  (1080p ~30 fps). Both are pushed to the phone; `gfx/` changes are not committed or published.
  Seen once at the venus bind: SMMU context fault, SID 0x2100, iova 0 (not looked into yet).
  19:27: a status bar recording with device audio got 0 video frames ("Failed to allocate ...
  usage 10303: -129", a binder transaction failure, not reproduced), "stop failed", and the
  user lost all sound afterwards. Sound is back after restarting the audio services; PCM, routing
  and amplifiers read normal. Open: whether it happens again, recording with and without sound.
  19:33: the -129 was not a bug of the images: after the live swap of the allocator (`stop; start`)
  mediaserver had not been restarted and kept the dead binder. Restarted media, media.swcodec and
  cameraserver. After swapping the allocator live, restart these too (or reboot).
  19:37: status bar recording confirmed in the log (video and mic audio). Telegram could not open
  its own Android/data cache (EACCES, FUSE) after the live `stop; start`; reboot expected to
  fix it, to be checked. Do not swap vendor services live that way again: reboot instead.
- NFC reading verified at 19:56 in the log: ISO-DEP type A card detected, reselect works, the
  reader app got reader mode. NDEF check fails as expected for such a card. No transceive seen
  yet; card emulation / secure element untested. nq-nci driver and DT are still uncommitted.
- IR transmitter works (seen on a camera at 20:0x) once gpio115-118 are muxed to qup2 (&spi2
  had no pinctrl). Fixed in the DT, in the rebuilt image, not booted yet; commit the IR hunks
  after that check.
