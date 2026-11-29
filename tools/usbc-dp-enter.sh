#!/bin/sh
# Stage 2 of docs/usbc-dp-design.md, run on the tablet as root: ask a DisplayPort adapter to
# enter DP Alt Mode, then configure it (pin assignment C), through the USB-C firmware's
# SET_VDM_REQ (0x48). Bytes as the vendor max77705_alternate.c sends them. Owner approved.
# Refuses unless the adapter already reported SVID 0xff01. A reboot or a replug undoes it.
#   usbc-dp-enter.sh enter | configure | state
d=/sys/class/power_supply/max77705-charger/device
cmd() { # mailbox: opcode + data, then the short-command end
	i2ctransfer -f -y 0 w$(($# + 1))@0x25 0x21 "$@" && i2ctransfer -f -y 0 w2@0x25 0x41 0x00
	sleep 0.5
}
resp() { i2ctransfer -f -y 0 w1@0x25 0x51 r"$1"; }
flags() { echo "VDM_INT=$(i2cget -f -y 0 0x25 0x05) PD_INT=$(i2cget -f -y 0 0x25 0x04) CCST0=$(i2cget -f -y 0 0x25 0x0a) role=$(cat /sys/class/usb_role/*/role)"; }
get() { cmd 0x4b "$1"; echo "reply $1: $(resp 16)"; }
need_dp() {
	[ "$(cat $d/usbc_source_mode)" = 3 ] || { echo 3 > $d/usbc_source_mode; sleep 1; }
	cmd 0x4b 0x02
	case "$(resp 12)" in
	*"0x00 0x00 0x01 0xff"*) ;;
	*) echo "no DisplayPort SVID reported (adapter plugged?): nothing sent"; exit 3 ;;
	esac
}
case "$1" in
state) flags; get 0x04; get 0x10; get 0x11 ;;
enter)
	need_dp
	cmd 0x48 0x09 0x04 0x81 0x01 0xff
	echo "sent Enter Mode: $(resp 8)"
	sleep 1; flags; get 0x04; get 0x10 ;;
configure)
	need_dp
	cmd 0x48 0x0a 0x11 0x81 0x01 0xff 0x06 0x04 0x00 0x00
	echo "sent DP Configure (pin C): $(resp 8)"
	sleep 1; flags; get 0x11; get 0x10 ;;
*) echo "usage: $0 enter|configure|state"; exit 2 ;;
esac
