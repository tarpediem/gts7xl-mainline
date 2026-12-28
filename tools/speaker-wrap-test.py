#!/usr/bin/python3
# SPDX-License-Identifier: MIT
"""Do loud samples reach the speaker amplifiers intact? (run on the tablet, desktop session)

Plays a 997 Hz tone at several digital levels straight to the hardware sink (no limiter)
and records it with the built-in microphones. The amplifiers are turned down by the same
amount as the tone is loud, so it stays quiet. Samples that wrap give harmonics as strong
as the tone itself; a clean path keeps them far below."""
import subprocess, sys, time, wave
import numpy as np

SINK = "alsa_output.platform-sound.HiFi__Speaker__sink"
MIC = "alsa_input.platform-sound.HiFi__Mic__source"
AMPS = ["Top Left", "Top Right", "Bottom Left", "Bottom Right"]
RATE, F = 48000, 997


def amp(name, value=None):
    if value is None:
        out = subprocess.run(["amixer", "-c0", "cget", f"name={name}"], capture_output=True, text=True).stdout
        return out.rsplit("values=", 1)[1].strip()
    subprocess.run(["amixer", "-q", "-c0", "cset", f"name={name}", str(value)], check=True)


def measure(level):
    t = np.arange(int(RATE * 2.6)) / RATE
    x = 10 ** (level / 20) * np.sin(2 * np.pi * F * t) * np.clip(np.minimum(t, t[-1] - t) / 0.05, 0, 1)
    with wave.open("/dev/shm/tone.wav", "wb") as w:
        w.setnchannels(2); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes(np.repeat(np.round(x * 32767).astype("<i2"), 2).tobytes())
    rec = subprocess.Popen(["pw-record", "--target", MIC, "--rate", str(RATE), "--channels", "2",
                            "--format", "s16", "/dev/shm/rec.wav"])
    time.sleep(0.6)
    subprocess.run(["pw-play", "--target", SINK, "--volume", "1.0", "/dev/shm/tone.wav"])
    rec.terminate(); rec.wait()
    with wave.open("/dev/shm/rec.wav", "rb") as w:
        y = np.frombuffer(w.readframes(w.getnframes()), "<i2").reshape(-1, w.getnchannels())[:, 0] / 32768
    n = RATE
    power = [np.sqrt(np.mean(y[i:i + n] ** 2)) for i in range(0, len(y) - n, 2400)]
    s = np.abs(np.fft.rfft(y[2400 * int(np.argmax(power)):][:n] * np.hanning(n))) / n * 4
    peak = lambda f: s[f - 4:f + 5].max()
    tone = peak(F)
    rest = np.sqrt(sum(peak(F * k) ** 2 for k in range(2, 16)))
    return 20 * np.log10(tone + 1e-9), 100 * rest / tone


old = {f"{a} {c} PCM Volume": amp(f"{a} {c} PCM Volume") for a in AMPS for c in ("Digital", "Analog")}
subprocess.run(["wpctl", "status"], stdout=subprocess.DEVNULL)
vol = subprocess.run(["pactl", "get-sink-volume", SINK], capture_output=True, text=True).stdout.split("/")[1].strip()
try:
    subprocess.run(["pactl", "set-sink-volume", SINK, "100%"])
    for level in map(float, sys.argv[1:] or ("-12", "-7", "-5", "-3", "-0.5")):
        for a in AMPS:                  # 0.125 dB steps, 817 = 0 dB
            amp(f"{a} Digital PCM Volume", int(817 - 8 * (18 + level)))
        tone, dist = measure(level)
        print(f"{level:6.1f} dBFS: microphone {tone:6.1f} dB, harmonics {dist:6.1f} %", flush=True)
finally:
    for k, v in old.items():
        amp(k, v)
    subprocess.run(["pactl", "set-sink-volume", SINK, vol])
