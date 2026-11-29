#!/bin/bash
# Test switch for the speaker-protection DSP: son-dsp.sh on|off|status (nothing persists a reboot).
# Never switch the amps under a running stream: that stalled playback (pointer frozen, no sound
# at all) on 2026-11-29. The script stops PipeWire around the switch.
# The calibration file holds "amp-name|i2c-address|rdc" lines read from the factory data.
export XDG_RUNTIME_DIR=/run/user/$(id -u)
CAL=$HOME/.config/gts7xl-spk-cal
b() { printf '0x%02x 0x%02x 0x%02x 0x%02x' $(($1>>24&255)) $(($1>>16&255)) $(($1>>8&255)) $(($1&255)); }
rd() { sudo i2ctransfer -f -y 11 w4@$1 $(b $2) r4; }
wr() { sudo i2ctransfer -f -y 11 w8@$1 $(b $2) $(b $3); }
set_() { amixer -c0 sset "$1" "$2" >/dev/null; }
UNITS="pipewire.socket pipewire-pulse.socket pipewire.service pipewire-pulse.service wireplumber.service"
audio_stop() {
	systemctl --user stop $UNITS
	for _ in $(seq 20); do grep -q closed /proc/asound/card0/pcm0p/sub0/status && return; sleep 0.5; done
	echo "playback still open, nothing changed" >&2
	audio_start; exit 1
}
audio_start() { systemctl --user start pipewire.socket pipewire-pulse.socket wireplumber.service pipewire-pulse.service; }
case ${1:-status} in
on)
	audio_stop
	while IFS='|' read -r a _ _; do set_ "$a PCM Source" ASP; done < $CAL
	sleep 1
	while IFS='|' read -r a addr rdc; do
		set_ "$a DSP1 Preload" off; sleep 0.5; set_ "$a DSP1 Preload" on; sleep 2
		set_ "$a DSP RX1 Source" ASPRX1
		id=$(amixer -c0 controls | grep "$a DSP1 Protection cd CAL_AMBIENT'" | cut -d, -f1)
		amixer -c0 cset "$id" 0x00,0x00,0x00,0x1d >/dev/null
		wr $addr 0x2800224 $rdc; wr $addr 0x280022c 1; wr $addr 0x2800230 $((rdc + 1))
	done < $CAL
	while IFS='|' read -r a _ _; do set_ "$a PCM Source" DSP; done < $CAL
	audio_start ;;
off)
	audio_stop
	while IFS='|' read -r a _ _; do set_ "$a PCM Source" ASP; done < $CAL
	sleep 1
	while IFS='|' read -r a _ _; do set_ "$a DSP1 Preload" off; done < $CAL
	audio_start ;;
esac
while IFS='|' read -r a addr _; do
	echo "$a: source=$(amixer -c0 sget "$a PCM Source" | awk -F"'" '/Item0/{print $2}') calibration=$(rd $addr 0x2800234 | awk '{print $4}') etat=$(rd $addr 0x2800214 | awk '{print $4}')"
done < $CAL
