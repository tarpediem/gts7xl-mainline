#!/bin/bash
# PD source capabilities of the attached charger, run on the tablet as root. Only reads: the
# CURRENT_SRCCAP mailbox command (0x30), answer per vendor max77705_current_pdo(): data[1]
# bits 2:0 = PDO count, 5:3 = selected PDO, then 4 bytes per PDO (10 mA and 50 mV units).
# Also prints the CC/PD/BC state. Requests nothing: the voltage does not change.
bus=0
r() { i2cget -y -f $bus 0x25 "$1"; }
echo "CC_STATUS0=$(r 0x0a) BC_STATUS=$(r 0x08) PD_STATUS0=$(r 0x0c) PD_STATUS1=$(r 0x0d) USBC_STATUS1=$(r 0x06)"
P=/sys/class/power_supply/max77705-charger
echo "usb_type=$(cat $P/usb_type) input_limit=$(cat $P/input_current_limit) uA=$(cat /sys/class/power_supply/max170xx_battery/current_now)"
i2ctransfer -f -y $bus w2@0x25 0x21 0x30 && i2ctransfer -f -y $bus w2@0x25 0x41 0x00 || exit 1
sleep 0.5
read -ra d <<< "$(i2ctransfer -f -y $bus w1@0x25 0x51 r31)"
echo "reply: ${d[*]}"
[ "$((d[0]))" = $((0x30)) ] || { echo "no answer to 0x30"; exit 1; }
n=$((d[1] & 7)); cur=$(((d[1] >> 3) & 7))
echo "$n power profiles offered, number $cur in use"
for ((i = 0; i < n && i < 7; i++)); do
	o=$((2 + i * 4))
	pdo=$((d[o] | d[o + 1] << 8 | d[o + 2] << 16 | d[o + 3] << 24))
	if (((pdo >> 30) == 0)); then
		echo "  $((i + 1)): $((((pdo >> 10) & 1023) * 50)) mV, up to $(((pdo & 1023) * 10)) mA"
	else
		printf '  %d: other type (0x%08x)\n' $((i + 1)) "$pdo"
	fi
done
