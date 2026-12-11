#!/usr/bin/env bash
# Fetch ACK at the base of the series, apply kernel/patches and build Image.gz and the DTB.
# Everything lands next to this repository's files: common/ (kernel) and out/munch/.
#   scripts/codespace-kernel.sh [--no-build]
# Needs (Ubuntu): git make bc bison flex libssl-dev libelf-dev dwarves rsync cpio,
# clang, lld and llvm (a recent one, e.g. from apt.llvm.org), and rustup.
set -euo pipefail
ACK=$(cd "$(dirname "$0")/.." && pwd)
BASE=$(cat "$ACK/kernel/BASE")
SRC=$ACK/common OUT=$ACK/out/munch
if [ ! -d "$SRC/.git" ]; then
	git init -q "$SRC"
	git -C "$SRC" fetch --depth=1 https://android.googlesource.com/kernel/common "$BASE"
	git -C "$SRC" checkout -q -b munch FETCH_HEAD
	git -C "$SRC" config user.name >/dev/null || git -C "$SRC" config user.name codespace
	git -C "$SRC" config user.email >/dev/null || git -C "$SRC" config user.email codespace@localhost
	git -C "$SRC" am -q --3way "$ACK"/kernel/patches/*.patch
fi
git -C "$SRC" log -1 --format='applied up to: %s'
[ "${1:-}" = --no-build ] && exit 0

export RUSTUP_TOOLCHAIN=1.91.1
rustup toolchain install 1.91.1 --component rust-src,rustfmt >/dev/null
command -v bindgen >/dev/null || cargo install --locked bindgen-cli
M=(make -C "$SRC" O="$OUT" ARCH=arm64 LLVM=1 -j"$(nproc)")
mkdir -p "$OUT"
if [ ! -f "$OUT/.config" ]; then
	"${M[@]}" gki_defconfig
	(cd "$OUT" && "$SRC"/scripts/kconfig/merge_config.sh -m -O . .config \
		"$ACK"/configs/munch.config "$ACK"/configs/munch-extra.config)
	"${M[@]}" olddefconfig
fi
"${M[@]}" Image.gz qcom/sm8250-xiaomi-munch.dtb
ls -l "$OUT"/arch/arm64/boot/Image.gz "$OUT"/arch/arm64/boot/dts/qcom/sm8250-xiaomi-munch.dtb
