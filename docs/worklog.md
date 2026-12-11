# Work log: the ACK 6.18 port to the POCO F4 (munch)

Date: 2026-12-09. Everything was done on the host; the phone was not connected, nothing was
written to the device.

## Stage 1: reconnaissance (no cloning, no code)

1. **Host tools.** `dtc`, `mkbootimg`, `unpack_bootimg`, `avbtool`, `fastboot`, `adb`, `repo`,
   `lpunpack`, `simg2img` etc. are present. Missing: `clang lld llvm pahole ccache
   aarch64-linux-gnu-gcc`. The user installed them (checked: clang 23.1.5).
2. **Studied `~/mainline`** (Arch on kernel 7.4-rc5): 183 patches (0001–0113 munch hardware,
   0114–0165 CachyOS, 0166–0183 fixes, Venus, q6voice, MHI satellite), config fragments,
   `docs/hardware.md`, the rules in `AGENTS.md`.
3. **Took apart the dumps `~/boot.img`, `~/vendor_boot.img`, `~/dtbo.img`** (in the scratchpad):
   - there is a `vendor_boot` partition (header v3), so ABL takes the DTB and the vendor ramdisk
     from flash; therefore a new kernel boots only through U-Boot (as already done in
     `mainline/`);
   - the kernel on the phone is `4.19.325-cip137-st21-N0kernel` (built by the user), monolithic,
     the config was extracted from `IKCONFIG`;
   - the ramdisk of `boot.img` is TWRP; the ramdisk of `vendor_boot` is first stage init and
     `fstab.qcom`;
   - in `fstab.qcom`: `fileencryption=…+wrappedkey_v0`,
     `metadata_encryption=…:wrappedkey_v0`.
4. A report with the compatibility table vendor 4.19 ↔ kernel 6.18 and questions — in the chat.

## Stage 2: the work

### 2.1. Studying `~/gki` (the 5.15 port)

- `gki/msm-5.15` — Qualcomm's CLO tree with 31 munch commits: shims for vendor (ION ABI over
  dma-buf heaps, qseecom, kgsl, ICE through TZ, renaming of DT nodes for vendor,
  `selinux_force_permissive`).
- `gki/devkona` — the Android device tree (`fstab.qcom`, `init.target_515.rc`,
  `BoardConfig.mk`).
- `gki/crdroid/vfs` — the already unpacked `vendor` of the same A16 zip (fingerprint
  `V816.0.12.0.ULMMIXM`, build 2026-07-13 — matches `META-INF/com/android/metadata` of the zip).
  So `payload.bin` was not unpacked again.
- Found how 5.15 works with `wrappedkey_v0` keys: SCM `ES 0x05` (`CONFIG_SET_ICE_KEY_V2`) to
  program an ICE slot and `ES 0x07` to derive the secret.

### 2.2. Clone of ACK

- `git ls-remote`: the branch `android17-6.18` exists.
- `git clone --depth=1 -b android17-6.18` → `~/ack/common` (6.18.39, commit `c39c395ee`), tag
  `base-ack`.
- Mistakenly cloned the fork `olzhas0986/linux` as the 7.4 reference — its `master` does not
  match the patch series; the clone was removed.
- Instead the exact base `0d72e70dfd66` was fetched into the same repository (depth=1, tag
  `base-7.4`), and all 183 patches were applied to it in the worktree `~/ack/munch-7.4` — an
  exact copy of the 7.4 kernel for munch. This gave `git am -3` real three-way merges.

### 2.3. Checking encryption in ACK

- `drivers/soc/qcom/ice.c` in ACK accepts wrapped keys only with HWKM, which SM8250 does not
  have.
- `qcom_scm_derive_sw_secret` (`ES 0x07`) matches 5.15 in its arguments; `ES 0x05` is not in
  ACK.
- ICE is not described in `sm8250.dtsi` at all (UFS has only `reg 0x3000`, no ICE clock).
- The keys are created by the QTI keymaster through `/dev/qseecom` + ION — this is the main
  blocker.
- The outcome and options — `docs/encryption.md`.

### 2.4. Vendor audit

- 88 HALs were collected from the VINTF manifests (`vendor` + fragments + `odm`); 85 services
  from `etc/init`.
- Accesses to `/dev/*` (kgsl, qseecom, adsprpc, ipa, mhi, subsys, ion, …) and dependencies of
  the key HALs (`readelf -d`) were collected from all binaries and libraries of `vendor`.
- Sensors go through QMI/QRTR (the same UAPI as in mainline), FastRPC is needed only by
  `sscrpcd`.
- Result: every HAL is marked "keep / check / replace / remove / needs kernel work" —
  `docs/vendor-audit.md`.

### 2.5. Moving the patches to ACK (branch `munch` in `~/ack/common`)

The script `scripts/apply-series.sh` applies `mainline/kernel/patches` with `git am -3`,
skipping 0035–0052 (CAMSS) and 0114–0165 (CachyOS), and continues from where it stopped.

Conflicts and how they were solved:

| Patch | Reason | Solution |
|---|---|---|
| 0007 SMB5 | `qcom_smbx.c` is older in 6.18 | `BACKPORT:` of the file from `base-7.4` |
| 0016 MI2S | `sm8250.c` is older | `BACKPORT:` of the file |
| 0021 sound binding | the yaml is older | `BACKPORT:` of the file |
| 0023 SDX55M | MHI host moved far ahead in 7.4 | `BACKPORT:` of all of `drivers/bus/mhi/host` + `mhi.h` (`mod_devicetable.h` kept; no external users of the removed API) |
| 0028 qrtr HELLO | in 7.4 HELLO moved into the qrtr core | `BACKPORT:` of all of `net/qrtr` |
| 0030 ADSP heap | 6.18 has no remote heap node | the node + `memory-region`/`qcom,vmids` for FastRPC added by hand |
| 0054 CCI | `i2c-qcom-cci.c` is older | `BACKPORT:` of the file |
| 0063 qseecom | a different allowlist helper in 6.18 | took the version of the patch with the 6.18 helper |
| 0068 docs | — | fixed with a separate `fixup!` (my resolution script broke the RST) |
| 0091, 0104 mdt_loader | a different file layout and PAS API in 6.18 | the new functions were taken from `munch-7.4` and inserted into the 6.18 file (`scripts/port-mdt-loader.py`); `qcom_scm.c`/`mdt_loader.c` were **not** synced as a whole, otherwise all of the 6.18 remoteproc breaks |

More fixes:
- the `mhi.h` change did not get into the MHI sync commit → a separate commit;
- `gpu_zap_shader` — the only label the munch DTS did not find in the 6.18 `sm8250.dtsi` →
  `BACKPORT:` of one label.

122 commits in total on the branch `munch` on top of `base-ack`.

### 2.6. Config and build

- `out/cfg74/.config` — the munch 7.4 config (`defconfig` + `mainline/kernel/configs/*.config`),
  used only as a reference.
- `scripts/gen-munch-config.py` → `configs/munch.config`: 489 driver symbols from the 7.4 config
  that exist in ACK and live in `drivers/`, `sound/`, `net/qrtr|wireless|bluetooth|nfc`, all
  turned into `=y`. The GKI core (scheduler, mm, security) is not touched.
- `configs/munch-extra.config`: `LOCALVERSION=-munch`, pstore/ramoops.
- `scripts/build.sh`: `gki_defconfig` + fragments, `LLVM=1`, ccache, log in `logs/`, targets
  `Image` and `qcom/sm8250-xiaomi-munch.dtb`.
- The first build failed on the DTB (`gpu_zap_shader`) → fixed (see above).
- The second build (`-k`) was running at the time of writing: log
  `logs/build-20261209-152542.log`, no compile errors yet.

### 2.7. Documentation

- `README.md` — the structure of `~/ack`, the branch, the list of backports, the build.
- `docs/vendor-audit.md`, `docs/encryption.md`, this file.

## What is left of stage 2

- Bring the build to `Image` + `sm8250-xiaomi-munch.dtb` (fix compile errors if any: files
  backported from 7.4 may use API that 6.18 does not have).
- Then: Android ramdisks for U-Boot without `userdata`/`metadata`, an ICE patch for
  `wrappedkey_v0`, the keymaster decision (`/dev/qseecom` over the TEE driver or a clean
  `/data`).

## Continuation (2026-12-09, evening)

### ccache
- ccache was already called from `build.sh`, but with default settings (5 GB).
- `~/.config/ccache/ccache.conf`: `max_size = 40G`, `compression_level = 1`,
  `sloppiness = include_file_ctime,include_file_mtime,time_macros,file_stat_matches`.
- `build.sh`: `CCACHE_BASEDIR=~/ack`, fixed `KBUILD_BUILD_USER/HOST/TIMESTAMP`, `HOSTCC` through
  ccache too, ccache statistics at the end of the log.

### Build errors and fixes
- `pci_generic.c` (MHI from 7.4): no `devm_kzalloc_obj()`/`devm_kzalloc_objs()` →
  `BACKPORT: devres: add the devm_*_obj() typed allocation helpers` (without
  `__set_flex_counter`, like `__alloc_flex` in 6.18; `kzalloc_obj` etc. are already in ACK).
- `sm8250.c` from 7.4 pulls in new LPASS port IDs and 3-argument `sdw` helpers (≈6700 lines of
  `sound/soc/qcom`). Instead: the original 6.18 `sm8250.c` + the munch logic (0016, 0022): MI2S
  clock from the rate/format, clock off on shutdown, 96 kHz/S32 for `xiaomi,munch-sndcard`. A
  separate commit on top of the backport.
- q6voice: the APR callback in 6.18 has no `const` → removed `const` in `q6voice-common.[ch]`.

### Booting without U-Boot
- Took apart a working example `gki-out/boot-android.img`: boot image header v2, the DTB inside
  the image (ABL takes it rather than the DTB from `vendor_boot`, and applies `dtbo`),
  `msm-id <0x164 0x20001>`, `board-id <0x32 0>`, labels for `dtbo` (like `add-dtbo-sink.py`).
- Its ramdisk is 3 concatenated cpios: (0) the vendor ramdisk without recovery, (1) the generic
  ramdisk with `system/bin/init`, (2) 5.15 modules + a debug `init` → `init.real` wrapper for
  kgsl/SDE.
- Archives 0+1 are saved as `ramdisk/android-base.cpio` (sha256 of the source image in
  `ramdisk/SOURCE.sha256`); archive 2 is not needed for a monolithic kernel.
- `scripts/mkboot.sh`: header v2, `Image.gz` + `android-base.cpio` (+ `ramdisk/overlay/` if it
  exists) + DTB through `add-dtbo-sink.py`, the command line as in the example
  (`usbcontroller=a600000.usb`, `init_fatal_reboot_target=bootloader`,
  `firmware_class.path=/vendor/firmware`, `selinux_force_permissive`). The result is
  `out/boot/boot-ack.img` for `fastboot boot`.
- The build now makes `Image.gz`.
- Ported `selinux: Add selinux_force_permissive for bring-up` from `gki/msm-5.15` (the vendor
  build is `user`, `androidboot.selinux=permissive` will not work).

### The build passed (2026-12-09 16:10)
The last compile errors and fixes:
- `qcom_smbx.c`: `power_supply_desc.init` → `BACKPORT:` of the hook into the power supply core
  (field + call before `device_add()`).
- `net/qrtr`: `struct sockaddr_unsized` (7.x) → `struct sockaddr`.
- `panel-xiaomi-munch-l11r.c`: no `devm_drm_panel_add()` → `drm_panel_add()` + a devm action
  with `drm_panel_remove()`.
- `ov64b40.c`: 7.x v4l2 API → disabled in `configs/munch-extra.config` until CAMSS is ported.

Result:
- `out/munch/arch/arm64/boot/Image.gz` (21.9 MB), `Linux version 6.18.39-munch-g79a53627ae98`,
  clang 23.1.5; `out/munch/arch/arm64/boot/dts/qcom/sm8250-xiaomi-munch.dtb`; 0 warnings in the
  log.
- Of the 489 requested symbols of `munch.config` only 4 are not `=y` (`DMIID`,
  `MEDIA_HIDE_ANCILLARY_SUBDRV`, `PCI_LABEL`, `VIDEO_OV64B40`) — all munch drivers are built in.
- `scripts/mkboot.sh` → `out/boot/boot-ack.img` (26.7 MB): header v2, `msm-id <0x164 0x20001>`,
  `board-id <0x32 0>`, `dtbo` labels — the same structure as the working `boot-android.img`.
- Not yet tested on the device.

### First boot on the phone (boot1)
- The kernel started (8 penguins, PCIe/ath11k, UFS: LUNs visible), log from pstore:
  `logs/device/boot1-console-ramoops.txt`.
- Panic: first stage init — `realpath failed: /dev/block/by-name/super` → `Attempted to kill
  init`.
- Cause: ABL passes `androidboot.boot_devices=soc/1d84000.ufshc`, but in the mainline DT the node
  is `soc@0` (path `platform/soc@0/1d84000.ufshc`), so init does not create
  `/dev/block/by-name/*`.
- Fix: `mkboot.sh` renames `soc@0` → `soc` in the DTB for Android (kernel sources untouched).

### Second boot (boot2, soc@0 → soc)
- Log: `logs/device/boot2-console-ramoops.txt` (taken in TWRP after a forced reboot).
- First stage passed: `/metadata`, `super` (system/system_ext/product/vendor/odm), the SELinux
  policy, second stage, the servicemanagers.
- Then it hangs: no `/dev/qseecom` (the munch TEE driver gives the TEE subsystem, and on 6.18
  qseecom is also "untested machine, skipping"), `vendor.qseecomd` exits with 255, keymaster 4.0
  does not come up, `vold` waits for keystore2 forever. `/data` was not formatted.

### Option A: keymaster/qseecom/ICE, the existing /data (boot3–boot6)
- The allowlist in `qcom_scm` did not need changes: "untested machine" blocks only in-kernel
  clients (uefisecapp), the TEE front end and our driver register before that check.
- New in the kernel (branch `munch`):
  - `drivers/firmware/qcom/qcom_qseecom_compat.c` — `/dev/qseecom` with the downstream ioctl ABI
    (the ioctl set checked against `libQSEEComAPI.so`): load/query app, send cmd (+modfd),
    listeners (`RECEIVE_REQ`/`SEND_RESP` with copying in the context of qseecomd), RPMB
    `CHECK_PROV_STATUS`. TZ sees only qcom_tzmem; RPMB provision/erase are always rejected; apps
    are not unloaded.
  - `qcom_scm`: the RPMB listener is allowed only with `qcom_scm.qseecom_allow_rpmb=1` (refused
    by default, as in the mainline project); export of `qcom_scm_qseecom_rpmb_prov_status()`.
  - `drivers/dma-buf/heaps/ion_compat.c` — `/dev/ion` (msm-4.19 ABI) over the system heap.
  - UFS: read-only `UFS_IOCTL_QUERY` (librpmb does not start without it), `CONFIG_CHR_DEV_SG=y`.
  - ICE: node `crypto@1d90000` in sm8250.dtsi; TZ-wrapped key mode without HWKM
    (`ES 0x05 CONFIG_SET_ICE_KEY_V2`, storage=10 UFS), enabled by `qcom_ice.use_wrapped_keys=1`.
- boot3/4: the listeners 0x2000/0x4000/0x9000/0xb000/0xc000 rejected by TZ (-EINVAL): TZ wants a
  buffer size that is a multiple of a page (downstream registered the size of the ION buffer).
  Fixed.
- boot5: all listeners registered, keymaster (the TA left by the bootloader) works, **`/data`
  decrypted** (metadata + FBE `wrappedkey_v0` through ICE), `init_user0` passed. Reboot
  `netd1shot-fail`: the ROM (made for 4.19) sets `ro.bpf.kver_override=5.10.239`, netbpfload
  loads BPF for 5.10, while netd `getsockoptTest()` expects 6.x behaviour → abort. The tombstone
  is read from the same `/data` in the regular system.
- Fix without writing to partitions: `mkboot.sh` adds `/force_debuggable` and
  `/adb_debug.prop` with `ro.bpf.kver_override=<kernel version>` to the ramdisk (first stage init
  loads them last on an unlocked device).
- boot6: netd passes. The next blocker is graphics: `vendor.qti.hardware.display.composer` (the
  SDM HAL for the downstream msm DRM) SIGSEGV → surfaceflinger SIGABRT → `reboot zygote-fatal`.
- Debug cycle: `fastboot boot` → the phone reboots into the regular Android by itself → pstore
  (`console-ramoops-0`) of the previous boot and the tombstones are read through `adb su`.

## 2026-12-09 (evening): adb, a logger in /data, display (boot7–boot11)
- boot7: adb did not come up — `g1: couldn't find an available UDC`: vendor writes
  `a600000.dwc3`, we have `a600000.usb`; plus the built-in g_mass_storage. The dwc3 node is
  renamed in mkboot.sh.
- ABL takes only the first 512 bytes of the cmdline: the tail (softlockup_panic…) never arrived.
- boot8: adb works. A logger through `androidboot.init_rc` + rc/script in DTB properties.
  SDM composer: `DRMMaster::Init: drmOpen failed` → SIGSEGV in HWCSession::Init.
- msm-mdss -22 in all boots: `Couldn't find UBWC config data` — the root compatible after the ABL
  overlays is `qcom,kona-mtp`. boot9: fixup → DRM msm came up, but DSI: pclk0 rcg.
- boot10: + refgen and MDSS reset → `pclk0 stuck at off` from
  `__clk_core_update_orphan_hold_state` (ACK hold-state until sync_state), byte clk -16.
- boot11: CLK_DONT_HOLD_STATE for the DSI clocks of dispcc → the panel works from msmdrmfb (the
  penguins are brighter).

## HANDOFF archive (moved 2026-12-10, verbatim; current state — in HANDOFF.md)

### History: where we stopped before (partly outdated, current state — in "NOW")
Done and verified in this session:
- **adb works on our kernel** (without root: ro.debuggable from adb_debug.prop is not applied,
  but the key from /data fits, the `log` group is there → `adb logcat`, `adb shell dmesg`).
  Why it did not work: vendor writes the UDC name `a600000.dwc3` (init.target.rc) → in mkboot.sh
  the node `usb@a600000` is renamed to `dwc3@a600000`,
  `androidboot.usbcontroller=a600000.dwc3`; the legacy `g_mass_storage` is off
  (`CONFIG_USB_MASS_STORAGE`).
- **Logger in /data** (`debug/munchlog.rc` + `debug/munchlog.sh`): mkboot.sh puts them into the
  DTB (`/munchdbg/{rc,sh}`, visible as `/proc/device-tree/munchdbg/*`), cmdline
  `androidboot.init_rc=/proc/device-tree/munchdbg/rc`; this rc imports the regular init.rc and
  all of `etc/init`, and runs the script on post-fs-data. Result:
  `/data/local/tmp/munchlog/bootN/` (logcat.txt, dmesg.txt, getprop.txt, ps.txt, state.txt,
  info.txt; sync every 2 s). Read from stock:
  `adb shell su -c 'ls /data/local/tmp/munchlog'`. Turn off: `MUNCHLOG=0 scripts/mkboot.sh`.
- **ABL cuts the cmdline at 511 bytes** (extra_cmdline is lost) — mkboot.sh now fails if it is
  longer. Removed swiotlb, loop.max_part, androidboot.console, softlockup/hung_task_panic.
- **The display works on mainline msm DRM** (DPU+DSI+panel, msmdrmfb, `card1`, `renderD128`;
  Adreno bound). Three causes, all committed:
  `93d2907e2` the ABL dtbo overlays replaced the root compatible with `qcom,kona-mtp` → the UBWC
  config was not found → msm-mdss -22 (was in all of boot1–10); fix
  `CONFIG_QCOM_ABL_DT_FIXUP` + mkboot.sh keeps `/mainline-compatible`, `/mainline-model`.
  `52118b36d` DT: refgen for DSI + MDSS `resets` (as in 7.4).
  `d7deda9bc` dispcc: `CLK_DONT_HOLD_STATE` for byte/pclk (ACK held the bootloader's clocks →
  pclk0 stuck off, byte clk -EBUSY, DCS -110/-22).

Graphics, stage 1 (boot12–13, verified):
- Overlay from /data: `debug/munchgfx.sh` (DTB `/proc/device-tree/munchdbg/gfx`, `exec_start`
  on early-boot) bind mounts `/data/local/tmp/munch-gfx/vendor/*` over `/vendor/*`, the
  directories listed in `munch-gfx/dirs` as a whole (now `lib64/egl`); SELinux labels are copied
  from vendor. Log: `munchgfx:` in dmesg. Upload: `scripts/gfx-stage-mesa.sh` →
  `scripts/gfx-push.sh` (`--off/--on`).
- a650_sqe/gmu firmware from linux-firmware-qcom loads (GMU v2.1.8); zap is `a650_zap.mdt` from
  vendor (the name is replaced in the DTB in mkboot.sh).
- Mesa 26.3.1 (`~/ack/gfx/mesa`, build `gfx/build/mesa`, NDK r27c `~/ack/ndk/android-ndk-r27c`,
  cross file `gfx/cross/android-aarch64.ini`, API 33, libdrm 2.4.134 static): the Adreno names
  `libEGL/GLESv1_CM/GLESv2_adreno.so` + `libgallium_dri.so` in egl, Turnip as
  `vulkan.adreno.so`. **SurfaceFlinger RenderEngine: `OpenGL ES 3.2 Mesa 26.3.1`, vendor
  freedreno.** Mesa takes the "fallback gralloc" (not u_gralloc_qcom) — check when there are
  buffers on screen.
- Composer (built, NOT yet tested on the phone): drm_hwcomposer from the AOSP mirror
  `external/drm_hwcomposer` (`~/ack/gfx/drm_hwcomposer`, changes:
  `bufferinfo/legacy/BufferInfoQcom.*` — parsing of the QTI private_handle_t, magic 'gmsm',
  indices in a comment, a dump into logcat `qcom handle:` on the first buffer; without
  libui/libbase: native_handle_clone instead of mapper import, BT.2020 as constants). Build
  `gfx/hwc/meson.build` (NDK, API 35 — `gfx/cross/android35-aarch64.ini`), AIDL NDK code from
  `gfx/aosp/interfaces` (composer3 current as V4 notfrozen, graphics.common V5, common V2,
  drm.common V1) → `gfx/aidl-gen`. Linking: libcutils/libhardware from vendor (`gfx/devlibs`),
  link-only stubs of libbinder_ndk/libsync with the LLNDK symbols (`gfx/devlibs/stub`). STL is
  ndk1 static — do NOT use the C++ API of the platform libbase/libutils (different ABI,
  std::__1). Substitution: `scripts/gfx-stage-hwc.sh` puts the binary at the path of the QTI
  composer-service (bound by munchgfx); `debug/munchhwc.rc` (DTB `munchdbg/hwc`, `MUNCHHWC=0` —
  without it) on early-init writes the composer3 V4 VINTF fragment to the /mnt tmpfs and binds it
  over the QTI fragment + `vendor.gralloc.disable_ubwc=1`.

**boot17: the boot animation on screen** (Mesa freedreno → drm_hwcomposer → msm DSI).
What was needed besides the build: file permissions in munchgfx are copied from vendor
(otherwise the composer lacks +x); `vendor.hwc.drm.device=/dev/dri/card1` (card0 = the departed
simpledrm, the drmhwc scan stops there); commit `kgsl_sysfs_compat` (gpu_model=Adreno650v2 → the
QTI gralloc aligns the stride, otherwise Mesa "failed to create DRI image from FD" and SF abort
"Failed to create a valid texture").
The QTI handle layout is confirmed (magic data[2], width[4], format[8], size[15], offset[16]).
Logger: the files are now a+r for adb shell.
zygote: the cause was `Failed to create ashmem` (ashmem in ACK 6.18 is Rust only, the kernel had
no Rust) → `setprop sys.use_memfd true` on early-init in munchlog.rc — zygote/system_server are
stable.
system_server waited for `vendor.lineage.health.IChargingControl` (no charging sysfs) → its
VINTF fragment is replaced with an empty one on early-init (munchlog.rc).
Then SF crashed with "Failed to create a valid texture [1080,218] format:1": freedreno requires
the height of a linear buffer with a margin of up to 4 lines (overfetch of GMEM blits), the QTI
gralloc does not provide it ("invalid size 957440 vs 950272"). A Mesa change in
`src/gallium/drivers/freedreno/a6xx/fd6_resource.cc` (layout_resource_for_handle: accept a
linear import if the BO holds pitch×height) + rendering without GMEM:
`debug.mesa.fd.mesa.debug=sysmem,layout` (Mesa reads FD_MESA_DEBUG from debug.mesa.*), in
munchhwc.rc.
**boot20: sys.boot_completed=1 in ~56 s, bootanim stopped, focus on NotificationShade.**
The Mesa and drm_hwcomposer changes are in the clones `~/ack/gfx/*` without commits (make patch
files).
Verified by the user (boot20): touch, 120 Hz, keys work; glitches of the status bar icons, the
shade and the battery icon; brightness is not adjustable; no screenshots; switching 60→120 Hz
gives a second of black.
**boot21: a kernel with Rust (rustc 1.91.1 through rustup, RUSTUP_TOOLCHAIN in build.sh, HOSTCC
without ccache — rustc does not accept "ccache clang" as a linker); the config was recreated from
gki_defconfig + fragments. /dev/ashmem (ashmem_rust), sys.use_memfd removed from munchlog.rc,
boot_completed ~56 s.**
**boot19 (after Rust): minigbm instead of the QTI gralloc, without Mesa changes and without
sysmem.**
- gfx/minigbm (AOSP external/minigbm, branch munch): AIDL-only utilities
  (cros_gralloc/aidl_utils), allocator/mapper without HIDL/libgralloctypes/libbase. Build
  gfx/gbm/meson.build (static libc++): mapper.minigbm.so = stable-c mapper + gralloc0 (HMI),
  exporting only AIMapper_loadIMapper/HMI (mapper.map); gralloc.minigbm_msm.so -> symlink (the
  linker loads it once, one driver per process). A shared libc++_shared is impossible:
  /vendor/lib64 has an old NDK one and the linker finds it first.
- allocator: the minigbm binary over vendor.qti...allocator-service; init.qcom.rc starts it on
  post-fs (before /data) → munchhwc.rc: stop on post-fs, start on early-boot after munchgfx.
- VINTF: allocator AIDL V2 and mapper native 5.0/minigbm instead of the QTI HIDL (early-init,
  tmpfs+bind); ro.hardware.gralloc=minigbm_msm → Mesa "Using gralloc0 CrOS API".
- drm_hwcomposer: BufferInfoMinigbm; buffer import through the stable-c IMapper
  (utils/StableCMapper, the suffix from IAllocator.getIMapperLibrarySuffix), BufferInfoQcom
  removed.
- munchgfx: the directories of $S/overlays are merged with overlayfs (lib64/hw); it works from a
  copy in tmpfs (/mnt/munchgfx-root), the files in /data stay shell_data_file (otherwise shell
  cannot delete them: SELinux enforcing). Symlinks are out/gfx/links, created by gfx-push on the
  phone.
- Result: boot_completed ~58 s, screencap works, status bar/battery icons without artifacts.
- Beware: if the allocator crashes, its onrestart restarts SF and init slows down so much that
  adbd may not start (black screen without adb) → TWRP, logs in munchlog.
- TODO sepolicy: avc find mapper/minigbm (service_manager default_android_service).
**Battery/charging/Wi-Fi (prepared, not tested on the phone):**
- qcom_smbx (SMB5 + Quick Charge + temperature limits), bq27z561, dwc3 extcon, Type-C are
  already in the branch munch and match munch-7.4 (only 6.18 API adaptation). In boot18: the
  charger `pm8150b-charger` and the tcpm source are found by healthd; bq27 is silent on success —
  check /sys/class/power_supply. init.mi_thermald waits 5 s for `usb/type` (downstream names).
- Wi-Fi: ath11k built in, probe at ~2 s, no firmware → scripts/wifi-fw.sh puts amss/m3
  (linux-firmware) and board-2.bin (from bd_l11rgl.elf of the phone, like make-firmware.py of
  7.4) into out/ramdisk-fw/lib/firmware; mkboot adds them to the ramdisk.
- munchwifi (debug/munchwifi.sh, DT property wifi, post-fs-data): the factory MAC from
  /data/vendor/mac_addr/wlan.mac (written by the stock nv_mac) → `ip link set wlan0 address`;
  init: wlan.driver.status=ok (otherwise libwifi-hal writes ON into /dev/wlan of the downstream
  driver).
**Cleaning out 4.19 (strategy: the stock /vendor is a donor of firmware/calibrations/TAs; replace
HALs tied to the downstream kernel ABI with open ones, modelled on AOSP device/linaro/dragonboard
RB5; kernel shims only for TZ):**
- Revert of kgsl_sysfs_compat (5e3985fe0): not needed after minigbm.
- debug/munchvendor.rc (DT property vendor, imported from munchlog.rc): init forbids `override`
  from a DT rc ("across the treble boundary"), hence `on property:init.svc.X=restarting → stop X`
  for per_mgr, per_proxy, qrtr-ns, display-color, touchfeature, camera-provider (CamX),
  feature_enabler_client (QTEE smcinvoke), msm_irqbalance, dolbycodec2 (SIGSEGV, come back with
  audio). boot_completed ~44 s (was 58). touchfeature still restarts (it is not in VINTF even on
  stock, exits with status 0) — to investigate. dataadpl — for the "modem" item.
- Sudden resets: PMIC (stock) "Power-off reason: PS_HOLD", no panic in pstore; the last ACK line
  at 8 s is qseecom_compat "failed to load mlipay/eseservice -22". Suspicion: a TZ fatal on TA
  load — BUT pstore was read with stock 4.19 (the ramoops layout may differ, the "end" is not
  reliable; read it in TWRP). More likely a battery sag: in ACK bq27z561 showed 11%, 3.33 V,
  -731 mA discharge while connected to a PC port (SDP 500 mA, the charger took 230 mA). Test only
  with a charged battery (>50%) or on a mains charger.
- bq27z561 works (capacity/voltage/current/temp), Android sees the level. shell cannot read
  bd_l11rgl.elf in /vendor/firmware_mnt/image/qca6390 — take it from TWRP or with su on stock.
The plan without crutches: Rust (rustc 1.91.1 through rustup) → real ashmem; minigbm (msm)
instead of the QTI gralloc → remove the Mesa change and sysmem, check the glitches and the
screenshot; backlight; qcom_smbx/bq27z561.
It was: check picture/touch, sysmem performance; battery (qcom_smbx/bq27z561), Rust for real
ashmem, audio/Wi-Fi/modem.

Next steps:
1. **Android graphics**: the SDM composer crashes in `HWCSession::Init` (`DRMMaster::Init:
   drmOpen failed` — it looks for the downstream `msm_drm`/SDE). An open stack is needed:
   drm_hwcomposer + Mesa (freedreno/Turnip) + minigbm/gralloc. Not decided: how to build (AOSP
   tree/NDK) and how to slip in the HALs without writing to vendor — now possible through our
   init_rc (own services + bind mounts over /vendor from /data). Discuss with the user.
2. GPU firmware: `qcom/a650_sqe.fw` not found (at 0.8 s /vendor is not mounted yet; the vendor
   version 0x093 is older than the needed 0x095 — take it from linux-firmware, see
   ~/mainline/docs/hardware.md).
3. venus: looks for `qcom/sm8250/xiaomi/munch/venus.mbn` (not on firmware_class.path); camss -22
   (C-PHY patches postponed); the CamX HAL crashes (expected).
4. Not committed, outside git: `~/ack/scripts/mkboot.sh`, `configs/munch-extra.config`,
   `debug/`.

### Debug cycle (outdated: the phone no longer falls back to stock on a crash; see "NOW")
1. `adb reboot bootloader` → `fastboot boot ~/ack/out/boot/boot-ack.img` (~28 s transfer).
2. Our kernel crashes/reboots → the phone goes to the **regular Android (4.19, KernelSU)** with
   authorized adb (or to TWRP on `init_user0_failed`).
3. Log of the previous boot: `adb shell 'su -c "cat /sys/fs/pstore/console-ramoops-0"'` (in
   TWRP — `adb exec-out cat ...`). Tombstones are in `/data/tombstones` (the same /data; select
   by `Kernel Release: '6.18...`). Note: on `zygote-fatal` the tombstones of boot6 stayed zeroed
   (not flushed in time) — hence the need for a live adb.
4. A live adb works for ~1–3 min until init reboots (zygote-fatal); the logger in /data keeps
   everything after the reboot too. g_serial is off, there is no serial console any more.

### Useful facts
- ABL takes the DTB from boot.img v2; it needs `qcom,msm-id <0x164 0x20001>`,
  `qcom,board-id <0x32 0>`, 133 dtbo labels; `androidboot.boot_devices=soc/1d84000.ufshc` → the
  node must be `soc`.
- ACK `firmware_class.path` takes comma separated paths.
- The keymaster TA is already loaded by ABL; our driver loads cmnlib/cmnlib64 from
  `/vendor/firmware_mnt/image`.
- The kernel builds without warnings (clang 23, ccache).

**Panel (2026-12-09):**
- Brightness: the backlight was named after the DSI device (ae94000.dsi.0), while the Lineage
  light HAL and the vendor rc look for panel0-backlight → e8cc1a077 (rename). Built, not yet
  tested on the phone.
- Black screen 60↔120 (was: a mode change = a full modeset, the panel was turned off). Done (NOT
  committed, NOT tested on the phone):
  - drm_panel: a new optional .switch_mode + drm_panel_can_switch_mode/drm_panel_switch_mode;
  - msm/dsi: the host remembers the mipi_dsi_device; can_switch_mode = cmd mode, the same size
    and pclk, the panel can switch_mode; switch_mode = set_display_mode + drm_panel_switch_mode;
  - msm_atomic_check: drm_atomic_helper_check split into steps, between check_modeset and
    check_planes kms->can_switch_mode clears mode_changed (except for a CRTC that needs a modeset
    for another reason: ctm, clone, cdm);
  - dpu: dpu_kms_can_switch_mode → dpu_encoder_can_switch_mode (single DSI cmd); in
    dpu_crtc_atomic_begin on a new mode without a modeset → dpu_encoder_switch_mode (the panel,
    then cached_mode + reprogramming of the tear check through the phys op switch_mode);
  - panel: 90 Hz removed; 60 Hz = vbp 8+2416, the same pclk as 120 Hz (322391 kHz); the switch
    sequence from stock (60 xx; f0 5a5a; fc 5a5a; b0 16; d1 2e; fc a5a5; f0 a5a5; 17 ms for
    60 Hz), a mutex against the backlight.
  To check: switching in settings without a black frame, no tearing at 60 Hz, the right mode
  after screen off/on, no "failed to switch" in dmesg.

**Panel, continued (2026-12-09 22:10):**
- Stripes while moving the brightness slider: DSI commands (0x51) went out in the middle of a
  frame transfer. dsi_host: dsi_wait4cmd_mdp_idle() — in cmd mode wait for
  DSI_STATUS0_CMD_MODE_MDP_BUSY to clear before DMA (like
  dsi_ctrl_wait_for_cmd_mode_mdp_idle downstream). Waits for a check.
- 60 Hz is "slow": a dumpsys SurfaceFlinger --latency <VRI-...launcher3...#N> measurement showed
  43 fps at 60 and ~74 at 120. The cause is the DSI link at 682 Mbit/s against stock's 1100
  (clockrate): the frame took the whole period. Panel: L11R_HFP 256 → pclk 391971 kHz for both
  modes → 1099 Mbit/s. Now 60 Hz is exactly 16.4–16.6 ms. 120 Hz: half of the frames 8.3 ms, the
  rest 16.7/25; the frames are ready in time but shown later — look at drm_hwcomposer composition
  (client, through the GPU), GPU devfreq simple_ondemand 305 MHz.
- dmesg: dsi_err_worker status=5 (TIMEOUT; the FIFO bit is almost always set because of the
  EMPTY flags) — to analyse.
- /sdcard: StorageManagerService hung in handleSystemReady → MediaCodecList → mediaserver → the
  codec list generator waited for the QTI Codec2 (hangs without msm_vidc) and Dolby (crashes).
  The VINTF fragments c2_manifest_vendor.xml and vendor.dolby.media.c2@1.0-service.xml are hidden
  in munchlog.rc, the services in munchvendor.rc. emulated;0 mounted, screenshots work on the
  phone. Video — later: venus (needs qcom/sm8250/xiaomi/munch/venus.mbn in ramdisk-fw) + an open
  V4L2 Codec2.
- No root (user build): read dmesg from /data/local/tmp/munchlog/bootN/dmesg.txt (written by
  munchlog).

**Glitches when dragging the brightness (2026-12-09 22:55, NOT solved, nothing committed):**
- Symptom: while dragging the brightness slider in the shade the screen turns into noise or into
  shifted stripes as wide as a DSC slice. It stays until the screen is turned off and on
  (reinitialization). Reproducible through adb: open QS (two swipes from the top),
  `input swipe 100 1600 900 1600 600` back and forth. Neither `settings put screen_brightness`
  nor scrolling QS gives errors.
- In dmesg: dsi_err_worker status=4, FIFO_STATUS 0x88881010 / 0xaaaa1010 (HS FIFO UNDERFLOW
  (+FULL) on all 4 lanes), status0 0x5 (MDP busy, DMA not running). dsi_err_worker does a sw
  reset only on CMD_MDP_FIFO_UNDERFLOW, there is no recovery for these errors.
- What was tried (in the tree now):
  1. Waiting for MDP_BUSY before DMA: fewer errors, but they remain.
  2. The hardware DMA window (TRIG_CTRL 0xc + DMA_SCHEDULE_CTRL2 0x104, like
     dsi_ctrl_hw_22_configure_cmddma_window): without MDP frames the window never comes, -110,
     the panel without backlight. Removed.
  3. Software arbitration DPU↔DSI (msm_dsi_host_frame_start/done from dpu_encoder_kickoff and
     dpu_encoder_frame_done_callback; dsi_cmd_wait_for_frame + waiting for MDP_BUSY; after DMA
     wait for !DMA_BUSY && !DSI_BUSY): no "still going out" messages, but the underflow remains.
  4. Brightness in LP (without clearing MIPI_DSI_MODE_LPM): fewer errors, but present.
  => It is probably not a collision of a command with a frame. Hypotheses: the MDP cannot feed
     data in time at 1.1 Gbit/s (MDP clock/DDR bandwidth, the shade with blur = many layers); go
     back to HFP 16 (682 Mbit/s) and compare; check dpu_core_perf (core clk, bw) at that moment.
- An image with tracing was built (munchdbg_* in dsi_host.c, calls in dpu_encoder_phys_cmd.c, an
  enum in msm_drv.h): a ring of 96 events (frame_start, ctl_start, te_rdptr, frame_done,
  pp_timeout, cmd_claim/trig/end/release, isr, err/err2 with raw FIFO/TIMEOUT/ACK/DLN0) is
  printed to dmesg on the first 20 DSI errors. The first version read STATUS0 from DPU interrupts
  and hung the phone (the DSI clocks were off); now the registers are read only in the context of
  the DSI host. This image has NOT been run yet.
- Remove before a commit: munchdbg_* and the old pr_err in dsi_fifo_status (already removed).
- pstore console-ramoops is cut off at ~8.7 s on every ACK boot — useless for late hangs.

**Brightness glitches — CAUSE FOUND (2026-12-10, boot35–37):**
- FIFO_STATUS on the error: HS FIFO UNDERFLOW on all 4 lanes, CMD_MDP_FIFO_UNDERFLOW (0x80) not
  set → not DPU/DDR but the byte clock domain. The hypothesis "60 Hz lowers the bandwidth vote"
  is wrong (errors at 120 Hz too; the count from the munchlog file lags by ~2 s, and
  dsi_err_worker is rate limited — count by total=N in a new line).
- Mechanism: msm_dsi_host_xfer_restore → link_clk_disable_6g → dev_pm_opp_set_rate(dev, 0)
  dropped the OPP vote after EVERY command; the next xfer_prepare → dev_pm_opp_set_rate(byte) did
  a full set, clk_round_rate(byte)=137421785 ≠ the current 137421771 → the PLL was reprogrammed
  in the middle of a frame (~280 µs), the underflow happened exactly in that window (clk event
  trace).
- Fix (NOT committed, dsi_host.c): link_clk_set_rate/enable/disable removed from
  xfer_prepare/restore (a transfer is only possible with power_on anyway, the clocks are already
  at the right rate). boot37: 0 DSI errors at boot and while dragging the slider at 120 and
  60 Hz.
- The user confirmed: no glitches. boot38: the workarounds are REMOVED (the dsi_arb_*/
  msm_dsi_cmd_frame_start/done arbitration and the calls in dpu_encoder.c, the MDP_BUSY wait
  before DMA and the idle wait after it, backlight back in HS, the backlight mutex kept) — 0 DSI
  errors at 120/60 Hz and after off/on.
- Was planned (done): check whether the earlier experiments are still needed
  (dsi_wait4cmd_mdp_idle, the dsi_arb_*/frame_start/done arbitration, backlight in LP) — remove
  them if possible to shorten the diff; remove munchdbg_*/munchclk/munchperf (dpu_core_perf.c)
  before a commit.

**120 Hz (2026-12-10, boot40–43, IN PROGRESS, nothing committed):**
- Measurement: scripts/frametest.sh (scrolling Settings; presentation intervals from SF
  --latency, gfxinfo). Baseline: 85% of frames on time, all layers CLIENT. SF: HWC missed ≈ all
  drops → the bottleneck is the present fence (kernel/cmd mode), not the GPU.
  clientCompositionFrames ≈ 100%.
- drm_hwcomposer saw 5 planes of 8: DPU gives every CRTC (DSI, DP) primary + cursor. Done
  (gfx/drm_hwcomposer, not committed): vendor.hwc.drm.use_cursor_planes (munchhwc.rc = 1);
  fallback on a failed test — widen CLIENT by one layer from the bottom, not everything at once;
  munchhwc diagnostics in Backend.cpp (MUNCHDBG). Composer logs are only in the munchlog
  logcat.txt (the main buffer is flooded by sscrpcd).
- HANG (boot41) and the kernel fix (common, not committed,
  dpu_plane.c/dpu_crtc.c/dpu_core_perf.c): the DPU bandwidth check looked at the old state
  (plane_fetch_bw was computed only in atomic_update, aggregate read crtc->state) → a committed
  configuration above 16.6 GB/s failed all following commits (-E2BIG, BAD_DISPLAY). Now
  dpu_plane_calc_perf() is in the crtc atomic_check, aggregate over the new states. 7.4 does not
  have this fixed either.
- Experiment: dpu_use_virtual_planes = true by default in dpu_kms.c (MUNCHDBG; the cmdline is
  full).
- GPU frequency A/B: setprop debug.munch.gpu_min <Hz> (munchlog.rc) — hardly affects smoothness.
- 058fb908d committed (bandwidth check against the new state).
- Tracing (MUNCHDBG, dpu_crtc.c dpu_munchtl + calls in dpu_encoder_phys_cmd.c; drm_hwc: fence
  wait in DrmAtomicStateManager.cpp) showed: the frame transfer took 7.4 ms of 8.33 (the frame
  goes at the line rate of the mode: vdisplay out of the vtotal lines of the period), the next
  kick only after pp_done → a window of <1 ms to commit. The present fence signals at once on
  kick.
- Fix (NOT committed, panel-xiaomi-munch-l11r.c): HFP 96, vtotal 3200 at 120 Hz (vbp 792), 6400
  at 60 Hz → transfer 5.55 ms, link 1088 Mbit/s, DPU core ≈435 MHz (level 460). As a side effect
  prefill no longer inflates the bandwidth → 7 planes pass, almost no GPU composition. timestats
  (scrolling Settings, 120 Hz): missed 41/505 → 5/506, janky 48 → 11, client 503 → 1. 60 Hz: 0
  drops. 0 DSI errors on 60↔120, brightness, off/on (boot45).
- Waits for: a visual check by the user → commit of the panel; remove MUNCHDBG (dpu_munchtl,
  munchhwc); decide about dpu_use_virtual_planes (now true in code — an experiment); turn the
  drm_hwcomposer changes (cursor planes, gradual fallback) into patches.

**Wi-Fi (2026-12-10, boot47–53):**
- Modem firmware from the phone: munchwifi (root) copies
  `/vendor/firmware_mnt/image/{qca6390,sdx55m}` once into `/data/local/tmp/munchfw` (shell
  cannot read the vfat of the modem partition: DAC) → on the host `out/modemfw/` (do not
  commit). SDX55M is there too: sbl1.mbn, qdsp6sw.mbn, efs1-3.bin…
- board-2.bin in the ramdisk does NOT work: ath11k takes amss.bin at ~2.08 s (still initramfs),
  and board-2.bin after the firmware's answer over QMI (~2.56 s), when first stage init has
  already done switch_root and freed the initramfs. ath11k prints any error (-ENOENT too) as
  "failed to fetch board data for … from board-2.bin".
- Solution: firmware in `/data/local/tmp/munch-fw` (scripts/wifi-fw.sh, push), the probe at 2 s
  fails cleanly (-110, no amss), munchwifi on post-fs-data appends the directory to
  `/sys/module/firmware_class/parameters/path` (0644, up to 10 paths) and binds 0000:01:00.0 →
  ath11k_pci; wlan0 after ~0.6 s, factory MAC. The same trick works for the modem's sbl1.mbn.
- The stock QTI Wi-Fi HAL: (1) without `/dev/wlan` "Failed to access driver state control param"
  → init creates the file /dev/wlan (early-init, wifi:wifi 0660); (2) then an abort in
  libwifi-hal.so: UBSan sub-overflow in
  GetSupportedIfaceCombinationCmd::derive_bridge_ap_support (ath11k interface combinations),
  plus no cld80211. → android.hardware.wifi-service.xml is hidden from VINTF,
  vendor.wifi_hal_legacy is stopped (munchvendor.rc). The framework works through wificond + the
  stock wpa_supplicant: Wi-Fi turns on, the scan finds networks (boot53).
- boot49 (hang of CPUs 1,2,5,6,7 at 8.78 s, no NMI answer) and boot52 (reset at ~8.04 s) — both
  in the window where qseecom_compat loads TAs (mlipay/soter64/eseservice/cmnlib64, loads OK at
  times, -22 at others). Looks like the old "sudden resets", not Wi-Fi (boot50/51/53 with the
  same Wi-Fi are fine).
- "Does not see the network" (Redmi Note 13, the AP turned on after the phone): the kernel sees
  it (debug/nlscan.c — an own nl80211 dumper without libnl/root: `nlscan scan|chans|reg`, NDK
  static build, /data/local/tmp/nlscan), the framework does not. ath11k does not set
  rx_status->boottime_ns → no NL80211_BSS_LAST_SEEN_BOOTTIME → wificond takes the TSF of the AP
  (its own clock), the framework throws away "old" results. Fixed in 90ee51308 (as in ath10k).
  After: the Redmi is in the list, autoconnect, DHCP, the gateway answers ping. 11n 72 Mbit/s,
  RSSI -30.
- L16A (vdd-wlan-3antenna of the stock dtbo, 3.024–3.304 V) added to the DTS as always-on — NOT
  committed: it did not change the scan, the need is not proven (A/B on RSSI/speed).
