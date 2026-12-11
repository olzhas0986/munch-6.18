# Android 17 / ACK 6.18 on the Xiaomi POCO F4 (munch)

A port on the `android17-6.18` kernel with mainline drivers and open HALs. State and details:
`docs/HANDOFF.md`.

## The kernel in a codespace

The `kernel/patches` series is already in `kernel_munch-6.18`, branch `android17-6.18`: a
`git pull` is enough there. The patches apply on `748ad54e2d52` (`kernel/BASE`).

Or do everything at once with the script of this repository (it downloads the base itself):

    scripts/codespace-kernel.sh            # download the base, apply kernel/patches, build
    scripts/codespace-kernel.sh --no-build # only apply the patches

The base of the series is recorded in `kernel/BASE`. The packages are listed at the top of the
script. The result: `out/munch/arch/arm64/boot/Image.gz` and
`.../dts/qcom/sm8250-xiaomi-munch.dtb`.

**Important:** what was tested on the phone is the kernel together with `android-compat` and
`experiments`. Without the shims the stock keymaster cannot decrypt `/data` until a replacement
appears in the device/vendor tree.

## What is here

| Directory | What |
|---|---|
| `kernel/patches` | the series on top of ACK: hardware support only |
| `kernel/android-compat` | shims for the stock HALs (`/dev/qseecom`, ION, UFS query, permissive); not applied by default |
| `kernel/experiments` | the virtual planes hack, not applied |
| `userspace/` | `drm_hwcomposer` and `minigbm` patches; their bases in `userspace/BASES` |
| `hal/` | audio HAL (tinyalsa), Bluetooth HAL (HCI over the kernel's hci0) and the torch module |
| `debug/` | init scripts of the debug boot (including modem, Wi-Fi, audio) |
| `scripts/` | build, boot.img, firmware, HALs |
| `configs/` | kernel config fragments |
| `mainline/` | the needed parts of the 7.4 project: modem userspace, boot.img helpers |
| `gfx/` | meson files of the graphics stack; replace `@ACK@` with the path of the repository |

## What is not here

Firmware, calibrations, the stock ramdisk (`ramdisk/android-base.cpio`) and the vendor dump
(`vfs/`, variable `VFS`): these are the manufacturer's files, take them from your own phone.
Without the ramdisk `scripts/mkboot.sh` cannot build `boot.img`. The `munchdbg` debug tracing is
not here either. The scripts other than `codespace-kernel.sh` assume a local machine (NDK, adb,
my toolchain).
