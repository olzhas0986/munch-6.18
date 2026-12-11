#!/bin/bash
# Build Image and the munch DTB from ~/ack/common with LLVM=1.
# Config: gki_defconfig + configs/munch.config + configs/munch-extra.config.
# Delete out/munch/.config to regenerate it from the fragments.
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
SRC=$ACK/common OUT=$ACK/out/munch LOG=$ACK/logs
mkdir -p "$OUT" "$LOG"
log=$LOG/build-$(date +%Y%m%d-%H%M%S).log
# ccache: size and sloppiness are in ~/.config/ccache/ccache.conf; paths under $ACK are hashed
# relative, and the build user/host/timestamp are fixed so that rebuilds hit the cache.
# ACK 6.18 is built with rustc 1.91.1 (build.config RUSTC_VERSION); pin it via rustup.
export RUSTUP_TOOLCHAIN=1.91.1
export CCACHE_BASEDIR=$ACK
export KBUILD_BUILD_USER=munch KBUILD_BUILD_HOST=ack
export KBUILD_BUILD_TIMESTAMP="$(git -C "$SRC" log -1 --format=%cd --date=rfc)"
M=(make -C "$SRC" O="$OUT" ARCH=arm64 LLVM=1 CC="ccache clang" HOSTCC=clang -j"$(nproc)")
{
  echo "src: $(git -C "$SRC" describe --always --dirty) $(git -C "$SRC" log -1 --format=%s)"
  clang --version | head -1
  if [ ! -f "$OUT/.config" ]; then
    "${M[@]}" gki_defconfig
    (cd "$OUT" && "$SRC"/scripts/kconfig/merge_config.sh -m -O . .config \
        "$ACK"/configs/munch.config "$ACK"/configs/munch-extra.config)
  fi
  # New symbols take their defaults instead of syncconfig waiting for an answer.
  "${M[@]}" olddefconfig
  "${M[@]}" "$@" Image.gz qcom/sm8250-xiaomi-munch.dtb </dev/null
  ccache -s | sed -n "1,6p"
} 2>&1 | tee "$log"
echo "log: $log"
ls -la "$OUT"/arch/arm64/boot/Image.gz "$OUT"/arch/arm64/boot/dts/qcom/sm8250-xiaomi-munch.dtb
