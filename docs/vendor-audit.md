# Vendor audit: HyperOS 1.0.12.0 Global blobs under crDroid 16 (munch)

Source: `gki/crdroid/vfs` (vendor) and `gki/crdroid/odm.img`, taken from
`crDroidAndroid-16.0-20260713-munch-v12.11.zip`. Same build as the zip: vendor fingerprint
`POCO/munch_global/munch:13/RKQ1.211001.001/V816.0.12.0.ULMMIXM`, built 2026-07-13,
security patch 2026-07-01. The current A17 install uses the same stock blobs.

Target: Android on ACK `android17-6.18` with the mainline drivers of munch (msm DRM, q6dsp ASoC,
ath11k, hci_qca, MHI SDX55, venus, CAMSS), open HALs as on Qualcomm RB5 (SM8250).

Counted from the VINTF manifests (vendor + fragments + odm): 88 HALs, 85 init services.
Raw data: `devnodes.txt` and `hal-list.txt` in the session scratchpad (regenerable, see end).

## Verdicts

**K** keep, interface is standard UAPI. **T** keep, test (probably works). **R** replace with
an open implementation. **D** drop (disable the service and remove its manifest entry).
**S** needs kernel work first (blocker).

### Boot, storage, security (blockers first)

| HAL / service | Kernel interface used | Verdict | Plan |
|---|---|---|---|
| `android.hardware.keymaster@4.0-service-qti` (`libqtikeymaster4`) | `/dev/qseecom` + `/dev/ion` (via `libQSEEComAPI`) | **S** | Needed to unwrap the existing FBE/metadata keys. Either a `/dev/qseecom` + legacy ION ABI layer on the munch TEE qseecom driver (0063-0108), or software KeyMint with a wiped `/data`. See `encryption.md`. |
| `android.hardware.gatekeeper@1.0-service-qti` | `/dev/qseecom` | **S** | Same as keymaster. |
| `vendor.qseecomd`, `qseecom-service`, `qteeconnector`, `vendor.ssgtzd` | `/dev/qseecom`, `/dev/smcinvoke` | **S** | `qseecomd` serves the TZ listeners (RPMB, file system) that keymaster needs. The munch TEE driver has listeners, but no `/dev/qseecom` ABI. |
| `boot-service.qti` (boot control) | block devices, `misc` | **K** | |
| `vendor.rmt_storage`, `vendor.tftp_server` | `rmtfs` shared memory, qrtr | **R** | `rmtfs` + `tqftpserv` from the mainline project (`modem/tqftpserv`). |
| `soter`, `mlipay`, `tui_comm`, `cacert` | qseecom TAs | **D** | Payments and secure UI. |
| `drm@1.3-service.widevine` | qseecom (L1) | **D** | Only Widevine L3 is possible later. `drm-service.clearkey`: **K**. |

### Graphics and media

| HAL / service | Kernel interface used | Verdict | Plan |
|---|---|---|---|
| `vendor.qti.hardware.display.composer-service` (+ `display.color`, `display.config`, `postproc`) | downstream SDE/msm_drm properties | **R** | `drm_hwcomposer` (composer3 AIDL) on msm DRM. |
| `vendor.qti.hardware.display.allocator-service`, `mapper-impl-qti-display`, `gralloc.default` | ION + downstream UBWC metadata | **R** | `minigbm` (msm backend) allocator + mapper, dma-buf heaps `system`. |
| Adreno blobs: `libGLESv2_adreno`, `vulkan.adreno`, `libgsl` | `/dev/kgsl-3d0` | **R** | Mesa freedreno (EGL/GLES) + Turnip (Vulkan) for Android, DRM msm backend. |
| `vendor.qti.hardware.memtrack-service` | kgsl sysfs | **D** | Optional HAL. |
| `vendor.qti.media.c2@1.0-service`, `media.omx` | downstream `msm_vidc` (`/dev/video32/33`) | **R** | Start with the software codecs of the system; later `v4l2_codec2` on upstream venus (stateful). |
| `vppservice`, `wifidisplayhalservice` | proprietary | **D** | |

### Audio

| HAL / service | Kernel interface used | Verdict | Plan |
|---|---|---|---|
| `android.hardware.audio.service` + `audio.primary.kona` | downstream audio-kernel mixer controls, `/dev/snd/hwC*` | **R** | Generic tinyalsa HAL (as RB5/db845c) with mixer paths taken from the mainline project's ALSA UCM for munch (TFA9874 + speaker protection, WCD938x). |
| `vendor.adsprpcd_audiopd`, `vendor.adsprpcd` | `/dev/adsprpc-smd` (downstream FastRPC ABI) | **D** | Upstream FastRPC has a different UAPI (`/dev/fastrpc-*`). |
| `dms-hal-2-0` (Dolby), soundtrigger, `audiohalext` | proprietary | **D** | |
| `bluetooth.audio` (AIDL) | none (system offload off) | **K** | Software A2DP path. |

### Connectivity

| HAL / service | Kernel interface used | Verdict | Plan |
|---|---|---|---|
| `android.hardware.wifi-service` + `libwifi-hal-qcom` | nl80211 + qcom vendor commands, `/dev/wlan` | **R** | Rebuild with the fallback legacy HAL (nl80211 only), as RB5 does with ath11k. |
| `wpa_supplicant`, `hostapd` | nl80211 | **T** | Driver private commands (`lib_driver_cmd_qcwcn`) fail harmlessly; rebuild with the default driver cmd lib if they block. |
| `android.hardware.bluetooth@1.0-service-qti` | `/dev/btpower`, `/dev/ttyHS0`, `/dev/smd` | **R** | AOSP `android.hardware.bluetooth-service.default` over HCI user channel (hci_qca in kernel loads the firmware). |
| `btconfigstore`, `bluetooth_sar`, `vendor.qti.hardware.bluetooth_audio` | proprietary | **D** | |
| `qcrild` x3, `radio-compat`, `vendor.qti.hardware.radio.*` (8), `ims*`, `data.*`, `vendor.cnd`, `vendor.netmgrd`, `vendor.dataqti`, `vendor.dataadpl`, `vendor.port-bridge`, `vendor.qmipriod`, `dpmQmiMgr`, `vendor.ipacm`, `tetheroffload` | ESOC (`/dev/subsys_*`, `/dev/mdm`), MHI UCI (`/dev/mhi_*`), IPA (`/dev/ipa*`), `rmnet_ctrl`, `smdcntl` | **D** (phase 1) | No open RIL exists for this modem. Phase 1 is Wi-Fi only. Later: a RIL on QMI over MHI (the mainline project already boots the SDX55 and runs ModemManager). |
| `gnss@2.1-service-qti`, `vendor.qti.gnss`, `gnss_service` | QMI LOC over qrtr (on SDX55) | **T** | Same `AF_QIPCRTR` UAPI; depends on the modem booting through mainline MHI + `sdx55-boot`. |
| `nfc-service.nxp`, `secureelement-hal_1_2`, `esepowermanager` | `/dev/nq-nci` (downstream char driver) | **S** (later) | Port the small downstream `nq-nci` char driver, or move to the kernel NCI stack. |

### Sensors, power, misc

| HAL / service | Kernel interface used | Verdict | Plan |
|---|---|---|---|
| `sensors@1.0-service` + `sensors@1.0-impl-xiaomi` + `libssc` | QMI over qrtr (`libqmi_cci`: `AF_QIPCRTR`) | **T** | Upstream qrtr UAPI is the same. Needs SLPI up through remoteproc. `sscrpcd` needs FastRPC (downstream ABI) for the sensor registry: expect partial failure. |
| `sensorscal-hal-1-0` | proprietary | **D** | |
| `health-service.qti`, `lineage_health`, `vendor.charger` | power_supply sysfs | **T** | Mainline names differ (`pm8150b-charger`, `bq27z561-0`). The generic BatteryMonitor scans types. Charging control nodes of `lineage_health` will be missing. |
| `vendor.hvdcp_opti`, `vendor.qti-chg-policy-sh`, `batterysecret` | downstream charger sysfs | **D** | The kernel driver (0011) does QC3 itself. |
| `power-service.lineage-libperfmgr` | cpufreq / sysfs | **T** | Adjust `powerhint.json` paths (no `msm_performance`). |
| `light-service.lineage` | `/sys/class/backlight`, `/sys/class/leds` | **T** | Panel backlight is DCS-driven in mainline: check the backlight device name. |
| `ir-service.lineage` | `/dev/lirc0` | **T** | Enable upstream `ir-spi` (LIRC) in the DTS. |
| `vendor.qti.vibrator` | downstream AW8697 leds sysfs | **S** (later) | No upstream AW8697 driver. |
| `vendor.usb-hal`, `vendor.usbgadget-hal` | configfs + `/sys/class/udc` | **T** | Controller is `a600000.usb` upstream (4.19: `a600000.dwc3`): set `androidboot.usbcontroller` on the command line. |
| `neuralnetworks_hal_service` (x2), `vendor.cdsprpcd`, `vendor.dspservice` | `/dev/msm_npu`, `/dev/cdsprpc-smd` | **D** | |
| `alarm-hal-1-0`, `time_daemon` | downstream RTC alarm, QMI time | **D** | Upstream `rtc-pm8xxx` is enough. |
| `touchfeature-hal-1-0`, `toucheventcheck`, `mi_thermald`, `feature_enabler_client`, `qccvndhalservice`, `capabilityconfigstore`, `camera.postproc` | Xiaomi/QTI sysfs | **D** | `capabilityconfigstore` can stay (config only). |
| `vendor.camera-provider-2-4` (CamX, `camera.qcom.so`) | Spectra `cam_req_mgr` | **D** | Later: libcamera Android HAL on CAMSS (main and ultrawide work on mainline). External USB camera provider: **K**. |

## What stays proprietary

Only firmware: `modem`, `dsp`, `bluetooth` partitions, `/vendor/firmware` (Venus, zap shader,
ADSP/CDSP/SLPI images, ath11k board data). No vendor userspace blob talks to a downstream
kernel ABI in the final setup except, if chosen, keymaster/gatekeeper through a `/dev/qseecom`
layer.

## Regenerating the raw lists

```
V=gki/crdroid/vfs
for f in $V/bin/* $V/bin/hw/* $V/lib64/*.so $V/lib64/hw/*.so; do
  strings -n 6 "$f" | grep -oE '/dev/[A-Za-z0-9_./-]+' | sort -u | sed "s|^|$f |"; done
```
