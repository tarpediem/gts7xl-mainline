#!/usr/bin/env bash
# E1-E3 of docs/max77705-usbc-pd-design.md, one step per call, on a BOOT kernel that already has
# the USB role switch and otg_vbus (r25 or later: no kexec, nothing flashed). The owner plugs and
# unplugs between calls. VBUS output is never enabled here; any VBUS seen aborts.
#
#   tools/usbc-mailbox-step.sh state    print the state only (any cable)
#   tools/usbc-mailbox-step.sh e1       read the USB-C firmware configuration (port empty)
#   tools/usbc-mailbox-step.sh e2e3a    FACTORY_TEST 0x00 (auto VBUS off), SET_ALTERNATEMODE 0x01
#   tools/usbc-mailbox-step.sh e3b      SET_ALTERNATEMODE 0x03 (source + VDM)
#   tools/usbc-mailbox-step.sh watch N  print the state and check VBUS once a second, N seconds
#
# Env: HOST (ssh destination of the tablet, default poubelle), OUT (log file).
# Exit: 3 = VBUS already there, nothing written; 4 = VBUS appeared (E2 re-sent: UNPLUG the adapter).
set -euo pipefail
H=${HOST:-poubelle}
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
OUT=${OUT:-$ROOT/build/usbc-mailbox-step.log}
mkdir -p "$(dirname "$OUT")"

remote() { # runs on the tablet as root: helpers + the given step
	ssh -o ConnectTimeout=6 "$H" 'sudo -n sh -s' -- "$@" <<'EOF'
mb_cmd() { i2ctransfer -f -y 0 w$(($# + 1))@0x25 0x21 "$@" && i2ctransfer -f -y 0 w2@0x25 0x41 0x00; }
mb_ans() { sleep 0.3; i2ctransfer -f -y 0 w1@0x25 0x51 r10; }
mb_read() { mb_cmd "$1"; echo "$1 -> $(mb_ans)"; }
dump() { for o in 0x0b 0x0d 0x0f 0x05 0x09; do mb_read "$o"; done; }
reg() { i2cget -f -y 0 "$1" "$2"; }
state() {
	echo "$(date +%T) CCST0=$(reg 0x25 0x0a) CCST1=$(reg 0x25 0x0b) BC=$(reg 0x25 0x08) INTOK=$(reg 0x69 0xb2) DTLS00=$(reg 0x69 0xb3) CNFG00=$(reg 0x69 0xb7) role=$(cat /sys/class/usb_role/*-role-switch/role) vbus=$(cat /sys/class/power_supply/max77705-charger/device/otg_vbus) cap=$(cat /sys/class/power_supply/max170xx_battery/capacity)"
}
# No VBUS and no boost: BC VBUSDet, CHGIN_OK, CHGIN_DTLS, CNFG_00 boost bit all clear. A value
# that cannot be read fails the check too.
novbus() {
	bc=$(reg 0x25 0x08) && ok=$(reg 0x69 0xb2) && d0=$(reg 0x69 0xb3) && c0=$(reg 0x69 0xb7) || return 1
	[ $((bc & 0x80)) = 0 ] && [ $((ok & 0x40)) = 0 ] && [ $(((d0 >> 5) & 3)) = 0 ] && [ $((c0 & 0x08)) = 0 ]
}
watch_vbus() {
	i=0
	while [ "$i" -lt "$1" ]; do
		state
		if ! novbus; then
			echo "ABORT: VBUS or boost seen with nothing that should supply it: UNPLUG THE ADAPTER"
			mb_cmd 0x54 0x00; mb_ans
			exit 4
		fi
		i=$((i + 1)); sleep 1
	done
}
otg_off() { cat /sys/class/power_supply/max77705-charger/device/otg_vbus | grep -q '^off' || { echo "otg_vbus is not off: stop"; exit 2; }; }
port_empty() { novbus || { echo "VBUS present (charger or PC still plugged?): nothing written"; exit 3; }; }
case "$1" in
state) state ;;
e1) state; dump ;;
e2e3a) otg_off; port_empty; echo "0x54 (auto VBUS off)"; mb_cmd 0x54 0x00; mb_ans; watch_vbus 5
	echo "0x55 0x01"; mb_cmd 0x55 0x01; mb_ans; watch_vbus 10; dump ;;
e3b) otg_off; port_empty; echo "0x55 0x03"; mb_cmd 0x55 0x03; mb_ans; watch_vbus 6 ;;
watch) port_empty; watch_vbus "$2"; journalctl -b -k --since -30s | grep -E "USB role|VBUS output|xhci|usb [0-9]" | tail -8 ;;
*) echo "unknown step $1"; exit 2 ;;
esac
EOF
}

case "${1:-}" in
state | e1 | e2e3a | e3b) step=$1 ;;
watch) step=watch ;;
*) sed -n 2,14p "$0"; exit 2 ;;
esac
echo "== $(date +%FT%T) $*" >>"$OUT"
set +e
if [ "$step" = watch ]; then remote watch "${2:-15}"; else remote "$step"; fi 2>&1 | tee -a "$OUT"
exit "${PIPESTATUS[0]}"
