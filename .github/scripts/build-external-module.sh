#!/usr/bin/env bash
# Usage: build-external-module.sh <module-src> [pack-dir] [extra make args...]
#   pack-dir: dir with .config, Module.symvers, include/generated/utsrelease.h,
#             include/config/kernel.release from a CI kernel build (default ~/kernel/module-pack;
#             download artifact kernel-module-pack-* from a build.yml run into it).
# Env: KERNEL_TREE (default ~/kernel/common), KBUILD_OUT (default /tmp/opencode/kbuild-ext).
set -euo pipefail

SRC=$(realpath "$1")
shift
PACK=${1:-$HOME/kernel/module-pack}
if [ $# -gt 0 ]; then shift; fi
TREE=${KERNEL_TREE:-$HOME/kernel/common}
OUT=${KBUILD_OUT:-/tmp/opencode/kbuild-ext}

# Prefer the user-local clang-18 toolchain (matches the kernel build
# compiler, which the kernel CFI/ABI requires) when present; otherwise
# fall back to system clang via LLVM=1. Selection stays local to this
# script: the system clang is never shadowed. Override with LLVM_PREFIX.
if [ -z "${LLVM_PREFIX:-}" ]; then
    if [ -x "$HOME/.local/llvm18/bin/clang" ]; then
        LLVM_PREFIX="$HOME/.local/llvm18/bin/"
        export LD_LIBRARY_PATH="$HOME/.local/llvm18-root/usr/lib/aarch64-linux-gnu:$HOME/.local/llvm18-root/usr/lib/llvm-18/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    else
        LLVM_PREFIX=1
    fi
fi

test -f "$PACK/.config"
test -f "$PACK/Module.symvers"
mkdir -p "$OUT"
STAMP="$OUT/.ext-prepare-stamp"
WANT=$( { sha256sum "$PACK/.config" "$PACK/Module.symvers"; printf 'sigall-off-v1 %s\n' "$LLVM_PREFIX"; } | sha256sum | cut -d' ' -f1)

if [ ! -f "$STAMP" ] || [ "$(cat "$STAMP")" != "$WANT" ]; then
    cp "$PACK/.config" "$OUT/.config"
    sed -i 's/^CONFIG_DEBUG_INFO_BTF_MODULES=y/# CONFIG_DEBUG_INFO_BTF_MODULES is not set/' "$OUT/.config"
    sed -i 's/^CONFIG_MODULE_SIG_ALL=y/# CONFIG_MODULE_SIG_ALL is not set/' "$OUT/.config"
    make -C "$TREE" O="$OUT" ARCH=arm64 LLVM="$LLVM_PREFIX" LLVM_IAS=1 olddefconfig modules_prepare
    cp "$PACK/Module.symvers" "$OUT/Module.symvers"
    cp "$PACK/include/generated/utsrelease.h" "$OUT/include/generated/utsrelease.h"
    cp "$PACK/include/config/kernel.release" "$OUT/include/config/kernel.release"
    touch "$OUT/include/generated/utsrelease.h" "$OUT/include/config/kernel.release"
    printf %s "$WANT" > "$STAMP"
fi

REL=$(cat "$PACK/include/config/kernel.release")
make -C "$TREE" O="$OUT" ARCH=arm64 LLVM="$LLVM_PREFIX" LLVM_IAS=1 KERNELRELEASE="$REL" M="$SRC" "$@" modules

for k in "$SRC"/*.ko; do
    [ -f "$k" ] || continue
    echo "== $k"
    readelf -p .modinfo "$k" | grep -E 'vermagic|name=' || true
done
