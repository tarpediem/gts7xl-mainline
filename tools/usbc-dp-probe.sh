#!/bin/sh
# Does the USB-C firmware negotiate DisplayPort Alt Mode with what is plugged in? Runs on the
# tablet as root and only reads. usbc_source_mode must be 3 first (source + vendor messages):
#   echo 3 > /sys/class/power_supply/max77705-charger/device/usbc_source_mode
# Then: usbc-dp-probe.sh [seconds]. The interrupt registers clear on read, so every bit seen is
# printed as it appears. Bits (vendor max77705-irq.c):
#   VDM_INT 0x05: 0 Discover Identity, 1 SVIDs, 2 Modes, 3 Enter Mode
#   PD_INT  0x04: 2 DP Status, 3 DP Configure, 4 Attention (hot plug)
n=${1:-90}
r() { i2cget -f -y 0 0x25 "$1"; }
seen_v=0; seen_p=0; last=""
i=0
while [ "$i" -lt "$n" ]; do
	v=$(($(r 0x05))); p=$(($(r 0x04)))
	seen_v=$((seen_v | v)); seen_p=$((seen_p | p))
	cur="cc=$(r 0x0a) cc1=$(r 0x0b) usbc1=$(r 0x06) usbc2=$(r 0x07) pd0=$(r 0x0c) pd1=$(r 0x0d) role=$(cat /sys/class/usb_role/*/role)"
	if [ "$v" != 0 ] || [ "$p" != 0 ] || [ "$cur" != "$last" ]; then
		printf '%s VDM_INT=0x%02x PD_INT=0x%02x %s\n' "$(date +%T)" "$v" "$p" "$cur"
	fi
	last=$cur
	i=$((i + 1))
	sleep 1
done
printf 'seen: VDM_INT=0x%02x PD_INT=0x%02x\n' "$seen_v" "$seen_p"
