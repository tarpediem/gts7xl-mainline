#!/usr/bin/env bash
# After BOOT r28 is flashed and running: install the files that need r28 and check it.
#   - UCM with the "Mic" device (PCM 2 = MultiMedia3 only exists from r28; on r24/r25 the whole
#     card loses its speaker sink with this file, so it must not be installed before r28)
#   - modules-load list for Waydroid's netd (the xt_* modules only exist from r28)
# Then checks: kernel, Venus decode at 2800x1752, mics, default sink, modules, ufw, Wi-Fi.
#
#   HOST=<ssh destination of the tablet> tools/post-flash-r28.sh
set -euo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
H=${HOST:?set HOST to the ssh destination of the tablet}
UCM=$ROOT/pmaports/device/testing/alsa-ucm-conf-samsung-gts7xl
NF=$ROOT/arch/gts7xl-device/files/gts7xl-waydroid-netfilter.conf

[ "$(ssh "$H" uname -r)" = 7.3.4-r28 ] || { echo "not running 7.3.4-r28" >&2; exit 1; }
scp -q "$UCM/HiFi.conf" "$UCM/51-gts7xl-speakers.conf" "$NF" "$H:/tmp/"
ssh "$H" 'set -e
sudo install -m644 /tmp/HiFi.conf /usr/share/alsa/ucm2/Samsung/gts7xl/HiFi.conf
sudo install -m644 /tmp/51-gts7xl-speakers.conf /usr/share/wireplumber/wireplumber.conf.d/51-gts7xl-speakers.conf
sudo install -m644 /tmp/gts7xl-waydroid-netfilter.conf /usr/lib/modules-load.d/gts7xl-waydroid-netfilter.conf
rm -f /tmp/HiFi.conf /tmp/51-gts7xl-speakers.conf /tmp/gts7xl-waydroid-netfilter.conf
sudo systemctl restart systemd-modules-load
export XDG_RUNTIME_DIR=/run/user/$(id -u)
systemctl --user restart wireplumber pipewire pipewire-pulse
sleep 6
# a restart can leave the raw speaker sink as default: put the protected one back
id=$(pw-dump | python3 -c "
import json,sys
for o in json.load(sys.stdin):
    if o.get(\"info\",{}).get(\"props\",{}).get(\"node.name\")==\"effect_input.gts7xl_speakers\": print(o[\"id\"])")
[ -n "$id" ] && wpctl set-default "$id"
echo "== kernel $(uname -r), $(systemctl --failed --no-legend | wc -l) failed units"
nmcli -t -f DEVICE,STATE dev | grep wlp
sudo ufw status | head -1
echo "== netd modules loaded: $(lsmod | grep -cE "^(ip6?table_(filter|nat|mangle|raw)|xt_(owner|bpf|connmark|socket|iprange|quota|mark|CT|IDLETIMER|NFLOG)) ") of 18"
echo "== audio"; wpctl status | grep -E "Speakers|Microphones"; wpctl inspect @DEFAULT_AUDIO_SINK@ | grep node.name
timeout 8 pw-record --channels 2 --format s16 --rate 48000 /tmp/pf.wav & sleep 4; kill %1 2>/dev/null; wait
python3 -c "
import wave,struct,math
w=wave.open(\"/tmp/pf.wav\"); d=w.readframes(w.getnframes()); s=struct.unpack(\"<%dh\" % (len(d)//2), d)
for c in (0, 1):
    x=s[c::2][9600:]; m=sum(x)/len(x); a=math.sqrt(sum((v-m)**2 for v in x)/len(x))
    print(\"mic ch%d %.1f dBFS (quiet room about -39)\" % (c, 20*math.log10(max(a,1e-9)/32768)))"
rm -f /tmp/pf.wav
echo "== video"; v4l2-ctl --list-devices | grep -A1 Venus | head -2
cd /tmp; ffmpeg -hide_banner -loglevel error -f lavfi -i testsrc2=size=2800x1752:rate=30 -t 1 -c:v libx264 -preset ultrafast -y pf.mkv
ffmpeg -hide_banner -c:v h264_v4l2m2m -i pf.mkv -f null - 2>&1 | grep -o "frame= *[0-9]*" | tail -1; rm -f pf.mkv
'
