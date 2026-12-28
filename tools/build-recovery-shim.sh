#!/usr/bin/env bash
# Build the RECOVERY and BOOT images that carry the boot shim, from a pmbootstrap export.
#
#   tools/build-recovery-shim.sh [--cmdline-from IMG [--drop-param WORD]] [BUILD_DIR]
#                                                      (BUILD_DIR default: build/)
#
#   --cmdline-from IMG  use the kernel cmdline of IMG (a previous recovery-shim/boot-shim
#                       image) instead of the one pmbootstrap wrote into boot.img: a kernel
#                       update for an already written root filesystem must keep its UUIDs.
#   --drop-param WORD   with --cmdline-from: remove that exact word from the cmdline
#                       (r29 drops cpuidle.off=1).
#   --add-params WORDS  with --cmdline-from: append these words (boot splash).
#
# Needs in BUILD_DIR: boot.img, vmlinuz, dtbs/sm8250-samsung-gts7xl.dtb (pmbootstrap export)
# and stock/boot-stock.img, stock/recovery.img (stock T976B firmware).
# Writes: shim-Image, boot-xz.img and boot-signed.img (intermediates, never flashed), and
#   recovery-shim.img         stock vbmeta blob kept, Samsung trailer -> flash with --keep-vbmeta (attempt A)
#   recovery-shim-signed.img  test-key AVB footer     -> flash with the disabled vbmeta (attempt B)
#   boot-shim.img             same kernel slot, ramdisk and cmdline, stock boot dtb, stock boot vbmeta
#                             blob moved after the image like magiskboot does -> flash with --keep-vbmeta
# Offline: nothing here talks to the tablet.
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tools=$root/tools
cmdline_from=""
if [ "${1:-}" = "--cmdline-from" ]; then
    cmdline_from=$(realpath "$2"); shift 2
fi
drop=""
if [ "${1:-}" = "--drop-param" ]; then
    [ -n "$cmdline_from" ] || { echo "--drop-param needs --cmdline-from" >&2; exit 1; }
    drop=$2; shift 2
fi
add=""
if [ "${1:-}" = "--add-params" ]; then
    [ -n "$cmdline_from" ] || { echo "--add-params needs --cmdline-from" >&2; exit 1; }
    add=$2; shift 2
fi
build=$(realpath "${1:-$root/build}")

for f in boot.img vmlinuz dtbs/sm8250-samsung-gts7xl.dtb stock/boot-stock.img stock/recovery.img; do
    [ -e "$build/$f" ] || { echo "build-recovery-shim.sh: missing $build/$f" >&2; exit 1; }
done

python3 "$tools/mkshim.py" --kernel "$build/vmlinuz" --dtb "$build/dtbs/sm8250-samsung-gts7xl.dtb" \
    -o "$build/shim-Image"
# Same initramfs, recompressed as xz: the zstd one no longer fits before the stock vbmeta
# blob since the QCA6390 firmware and modules went in (tools/xz_ramdisk.py).
python3 "$tools/xz_ramdisk.py" "$build/boot.img" "$build/boot-xz.img"
# Header fields of the stock boot image + the pmbootstrap cmdline (root/boot UUIDs).
if [ -n "$cmdline_from" ]; then
    cmdline=$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import sign_boot
print(sign_boot.get_cmdline(open(sys.argv[2], "rb").read()))' "$tools" "$cmdline_from")
    if [ -n "$drop" ]; then
        cmdline=$(python3 -c 'import sys; w = sys.argv[1].split(); d = sys.argv[2]
assert d in w, "not in cmdline: " + d; print(" ".join(x for x in w if x != d))' "$cmdline" "$drop")
    fi
    cmdline="$cmdline${add:+ $add}"
    echo "cmdline from $cmdline_from: $cmdline"
    python3 "$tools/sign_boot.py" --stock "$build/stock/boot-stock.img" --replace-cmdline "$cmdline" \
        "$build/boot-xz.img" "$build/boot-signed.img"
else
    python3 "$tools/sign_boot.py" --stock "$build/stock/boot-stock.img" "$build/boot-xz.img" "$build/boot-signed.img"
fi
# Kernel slot = shim; dtb and recovery_dtbo = the stock recovery's own, byte for byte.
python3 "$tools/mkrecovery.py" --stock-recovery "$build/stock/recovery.img" --stock-dt \
    --kernel "$build/shim-Image" --stock-footer "$build/boot-signed.img" "$build/recovery-shim.img"
python3 "$tools/mkrecovery.py" --stock-recovery "$build/stock/recovery.img" --stock-dt \
    --kernel "$build/shim-Image" "$build/boot-signed.img" "$build/recovery-shim-signed.img"
# BOOT: a normal power-on starts Linux (tools/mkboot.py). Too big for the stock vbmeta offset
# (BOOT is ~16 MB smaller than RECOVERY), so the blob moves, as on the Magisk BOOT.
python3 "$tools/mkboot.py" --stock-boot "$build/stock/boot-stock.img" --kernel "$build/shim-Image" \
    --relocate-vbmeta "$build/boot-signed.img" "$build/boot-shim.img"

(cd "$build" && sha256sum shim-Image recovery-shim.img recovery-shim-signed.img boot-shim.img \
    dtbs/sm8250-samsung-gts7xl.dtb)
