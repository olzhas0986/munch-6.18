# /data and /metadata encryption on ACK 6.18 (SM8250)

## What the phone uses

`fstab.qcom` (vendor_boot first stage ramdisk):

```
userdata  fileencryption=aes-256-xts:aes-256-cts:v2+inlinecrypt_optimized+wrappedkey_v0,
          metadata_encryption=aes-256-xts:wrappedkey_v0, keydirectory=/metadata/vold/metadata_encryption
```

Both FBE and metadata encryption use **hardware-wrapped keys, v0**, through the UFS inline
crypto engine (ICE). On SM8250 there is no HWKM; the keys are wrapped by TrustZone:

- the QTI keymaster TA (through `/dev/qseecom`) creates and stores the long-term wrapped keys
  and converts them to per-boot ephemeral blobs (`convertStorageKeyToEphemeral`);
- the kernel hands the ephemeral blob to TZ, which programs the ICE slot:
  SCM `SVC_ES (0x10)`, `CONFIG_SET_ICE_KEY_V2 (0x05)`,
  args `(slot, blob paddr, blob size, cipher=AES-256-XTS, data unit mask, storage type)`;
- the kernel asks TZ for the software secret (for fscrypt's key identifiers and the
  filenames key): `SVC_ES`, `DERIVE_RAW_SECRET (0x07)`, args `(blob paddr, size, out paddr, out size)`.

Reference implementation: `gki/msm-5.15/drivers/soc/qcom/crypto-qti-tz.c`,
`crypto-qti-common.c`, `drivers/firmware/qcom_scm.c` (the 5.15 port that reached the desktop).

## State of android17-6.18

| Piece | 6.18 | Needed |
|---|---|---|
| ICE in the DT of sm8250 | **absent**: `ufs_mem_hc` has only `reg = <0x01d84000 0x3000>`, no ICE clock | Add `reg-names = "std", "ice"` with `0x01d90000 0x8000` and `GCC_UFS_PHY_ICE_CORE_CLK` (`ufs-qcom` takes the legacy `"ice"` resource, `drivers/soc/qcom/ice.c:606`), as `gki` commit `e148e69e1` did for 5.15. |
| blk-crypto / fscrypt HW-wrapped keys | present (`BLK_CRYPTO_KEY_TYPE_HW_WRAPPED`, `FSCRYPT_ADD_KEY_FLAG_HW_WRAPPED = 0x1`, same value Android's vold uses) | nothing |
| `qcom_scm_derive_sw_secret()` | present, `ES 0x07`, **same arguments** as 5.15 `derive_raw_secret` | nothing |
| programming a wrapped key | `qcom_ice_program_wrapped_key()` refuses without HWKM ("Got wrapped key when not using HWKM"); uses `ES 0x04` with HWKM slot translation | **new**: a non-HWKM wrapped path with `ES 0x05` (`CONFIG_SET_ICE_KEY_V2`) |
| key type advertised | `qcom_ice_get_supported_key_type()` returns RAW without HWKM | return HW_WRAPPED on SM8250 when TZ has `ES 0x05` and `0x07` (`__qcom_scm_is_call_available`); `qcom_scm_has_wrapped_key_support()` also requires `0x08`-`0x0a`, which this TZ may not have, so it cannot be reused as is |
| `generate/prepare/import_key` (BLKCRYPTO ioctls) | HWKM only | `-EOPNOTSUPP` is fine: vold with `wrappedkey_v0` uses keymaster for these |
| keymaster with `/dev/qseecom` | **absent** (the munch TEE driver exposes the TEE subsystem, not `/dev/qseecom`) | see `vendor-audit.md`, first rows |

So the kernel side is a small patch (DT + about 100 lines in `qcom/ice.c` and `qcom_scm.c`),
but it is useless without a working QTI keymaster, which is the real blocker.

## Options

1. **Keep the existing /data**: kernel patch above + a `/dev/qseecom` ABI (and the legacy ION
   ioctls `libQSEEComAPI` uses) on top of the munch TEE qseecom driver, plus `qseecomd`
   listeners. Proven route on 5.15 (there with the downstream securemsm qseecom driver).
2. **Fresh /data**: software KeyMint/Gatekeeper from AOSP and plain (non-wrapped) inline
   encryption with raw keys (`fileencryption=aes-256-xts:aes-256-cts:v2+inlinecrypt_optimized`,
   upstream ICE supports raw keys through `ES 0x04` without HWKM). Needs a wipe of `userdata`
   and `metadata`, so it loses the current Android data and only fits a separate test install.

## Safety for the first boots

`fastboot boot` changes nothing on flash, but Android itself can: vold formats `/metadata`
or `userdata` when it decides they are corrupt (`formattable`), and a failed decryption with
`checkpoint=fs` and `init_fatal_reboot_target=recovery` lands in recovery, which may offer a
wipe. Until option 1 works:

- boot with a first stage `fstab` that has **no `userdata` and no `metadata` lines** (the
  vendor ramdisk is passed by U-Boot from RAM, nothing is flashed);
- keep a current TWRP backup of `userdata` and `metadata` before the first boot that mounts them.
