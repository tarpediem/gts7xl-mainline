#!/usr/bin/env bash
# kexec test of the Venus video decoder: boot a kernel (Image from a pmbootstrap apk) with a DTB
# (default: the one in the apk) on the tablet, check the decoder, leave the tablet in that kernel
# (STAY=1) or reboot to the BOOT kernel. Nothing is flashed.
#
#   tools/video-kexec-test.sh APK [DTB]
#
# Env: HOST (ssh destination of the tablet, required), BOOT_REL (default 7.3.4-r24), STAY=1 (do not reboot; run
# `ssh $HOST sudo systemctl reboot` yourself after the stream tests), APPEND (added to the running
# command line, e.g. systemd.unit=graphical.target; androidboot.* is dropped: the ABL fills the
# 2048-byte line).
#
# The GPU (GMU) does not survive kexec once it has been started: boot the BOOT kernel with
# `systemctl set-default multi-user.target` first (no GNOME, GPU never started), and pass
# APPEND=systemd.unit=graphical.target; the script puts graphical.target back as the default.
set -uo pipefail
SP=${SP:-/tmp/claude-1000/-home-tarpediem-Work-samsung-gts7xl-mainline/8218a82d-737f-4327-a27f-5970ee3d04e8/scratchpad}
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
APK=$1; DTB=${2:-}
REL=$(basename "$APK" .apk); REL=${REL#linux-samsung-gts7xl-}
BOOT_REL=${BOOT_REL:-7.3.4-r24}
H=${HOST:?set HOST to the ssh destination of the tablet}
OUT=$ROOT/build/video-test-$(date +%H%M%S); mkdir -p "$OUT"
s() { ssh -o ConnectTimeout=5 "$H" "$@"; }
r() { ssh -o ConnectTimeout=5 "$H" "sudo -n sh -c $(printf '%q' "$1")"; }
log() { echo "[$(date +%T)] $*" | tee -a "$OUT/run.log"; }
wait_up() { local i; for ((i=0;i<$1;i+=5)); do s true 2>/dev/null && return 0; sleep 5; done; return 1; }
wait_down() { local i; for ((i=0;i<$1;i+=2)); do s true 2>/dev/null || return 0; sleep 2; done; return 1; }

K=$OUT/k; mkdir -p "$K"; tar xzf "$APK" -C "$K" boot 2>/dev/null
[ -f "$K/boot/vmlinuz" ] || { echo "no kernel in $APK" >&2; exit 1; }
[ -n "$DTB" ] || DTB=$K/boot/dtbs/qcom/sm8250-samsung-gts7xl.dtb
exec 9>"$SP/tablet.lock"; flock -w 3600 9 || exit 1
s 'uname -r' | grep -qx "$BOOT_REL" || { log "not on $BOOT_REL"; exit 1; }
r "test -d /usr/lib/modules/$REL" || { log "no /usr/lib/modules/$REL on the tablet"; exit 1; }
r "test -f /lib/firmware/qcom/sm8250/samsung/gts7xl/venus.mbn" || { log "venus.mbn not installed"; exit 1; }
r 'cat /sys/firmware/fdt' > "$OUT/running.fdt"
python3 "$ROOT/tools/kexec_dtb.py" --new "$DTB" --running "$OUT/running.fdt" -o "$OUT/kexec.dtb" || exit 1
zcat "$K/boot/vmlinuz" > "$OUT/Image"
scp -q "$OUT/Image" "$OUT/kexec.dtb" "$H:/tmp/" && scp -q "$(realpath "$ROOT/build/initramfs")" "$H:/tmp/initramfs-test"
r "kexec -c -l /tmp/Image --dtb=/tmp/kexec.dtb --initrd=/tmp/initramfs-test --command-line=\"\$(tr ' ' '\\n' < /proc/cmdline | grep -v ^androidboot | tr '\\n' ' ') ${APPEND:-}\" 2>&1 | grep -v kcore; cat /sys/kernel/kexec_loaded" | tee -a "$OUT/run.log"
log "systemctl kexec"; r 'systemd-run --on-active=2 systemctl kexec' > /dev/null 2>&1
wait_down 60
wait_up 400 || { log "NOT BACK: owner needed"; exit 2; }
log "back"; r "systemctl set-default graphical.target" 2>&1 | tail -1; sleep 30
s "uname -r" | grep -qx "$REL" || { log "not on $REL"; exit 2; }
r "journalctl -b -k | grep -iE 'venus|qcom-venus|video-codec|aa00000' | cut -c1-200 | tail -30
v4l2-ctl --list-devices; for d in /dev/video*; do echo == \$d; v4l2-ctl -d \$d --list-formats-out --list-formats 2>&1 | grep -E \"'\" ; done
systemctl --failed --no-legend; nmcli -t -f DEVICE,STATE dev | grep wlp" 2>&1 | tee -a "$OUT/checks.txt"
if [ "${STAY:-0}" = 1 ]; then log "staying on $REL ($OUT)"; exit 0; fi
log "reboot to BOOT"; r 'systemd-run --on-active=2 systemctl reboot' > /dev/null 2>&1
wait_down 60; wait_up 400 || { log "not back after reboot: owner needed"; exit 2; }
sleep 30; r "uname -r; systemctl --failed --no-legend; nmcli -t -f DEVICE,STATE dev | grep wlp" | tee -a "$OUT/checks-back.txt"
log "done ($OUT)"
