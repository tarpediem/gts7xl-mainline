# tests/test_powerkey_resume.py
"""Omarchy copy of the power-key handler: the press that wakes the tablet from suspend
must leave the screen on, not toggle it off again."""
import os
import subprocess
import time
from pathlib import Path

from test_powerkey_hook import Rig, press

HOOK = Path(__file__).parent.parent / "arch" / "gts7xl-device" / "files" / "60-gts7xl-powerkey.sh"


def wait_for(predicate, seconds=5.0):
    deadline = time.monotonic() + seconds
    while not predicate() and time.monotonic() < deadline:
        time.sleep(0.02)
    return predicate()


def start(tmp_path, EXTRA_PATH="", **env):
    """Run the handler reading events from a FIFO, with a suspend counter at 0."""
    rig = Rig(tmp_path)
    stats = rig.sys / "power" / "suspend_stats"
    stats.mkdir(parents=True)
    rig.success = stats / "success"
    rig.success.write_text("0\n")
    os.mkfifo(rig.events)
    rig.env.update(env)
    if EXTRA_PATH:
        rig.env["PATH"] = EXTRA_PATH + ":" + rig.env["PATH"]
    rig.out = tmp_path / "out"
    proc = subprocess.Popen(rig.shell + [str(HOOK)], env=rig.env, text=True,
                            stdout=rig.out.open("w"), stderr=subprocess.STDOUT)
    fifo = open(rig.events, "wb", buffering=0)  # returns once the handler opens it
    return rig, proc, fifo


def logged(rig):
    return [line.removeprefix("gts7xl-powerkey: ") for line in rig.out.read_text().splitlines()
            if "watching" not in line]


def test_wake_press_keeps_screen_on(tmp_path):
    rig, proc, fifo = start(tmp_path)
    rig.success.write_text("1\n")                 # a suspend happened; this press woke it
    fifo.write(press(100.0, 0.2))
    assert wait_for(lambda: logged(rig) == ["display on"]), logged(rig)
    assert rig.state() == ("0", "0")
    fifo.write(press(105.0, 0.2))                 # the next press toggles as usual
    assert wait_for(lambda: logged(rig) == ["display on", "display off"]), logged(rig)
    fifo.close()
    assert proc.wait(timeout=10) == 0


def test_wake_press_after_blanked_suspend_turns_on(tmp_path):
    rig, proc, fifo = start(tmp_path)
    fifo.write(press(100.0, 0.2))
    assert wait_for(lambda: logged(rig) == ["display off"]), logged(rig)
    rig.success.write_text("1\n")
    fifo.write(press(200.0, 0.2))
    assert wait_for(lambda: logged(rig) == ["display off", "display on"]), logged(rig)
    assert rig.state() == ("0", "0")
    fifo.close()
    assert proc.wait(timeout=10) == 0


def test_counter_updated_just_after_the_wake_press(tmp_path):
    """The handler can run before the kernel counts the suspend: it looks again before blanking."""
    rig, proc, fifo = start(tmp_path)
    fifo.write(press(100.0, 0.2))
    time.sleep(0.15)                              # the press is read, the counter not yet written
    rig.success.write_text("1\n")
    assert wait_for(lambda: logged(rig) == ["display on"]), logged(rig)
    assert rig.state() == ("0", "0")
    fifo.close()
    assert proc.wait(timeout=10) == 0
