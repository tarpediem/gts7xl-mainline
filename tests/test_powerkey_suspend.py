# tests/test_powerkey_suspend.py
"""GTS7XL_SHORT=suspend (Omarchy image): a short press with the screen on suspends; with the
screen dark, or right after a suspend, it only turns the screen on."""
from pathlib import Path

from test_powerkey_hook import press
from test_powerkey_resume import logged, start, wait_for

ROOT = Path(__file__).parent.parent


def rig_with_suspend(tmp_path, bl_power="0"):
    bl = tmp_path / "sys" / "class" / "backlight" / "panel"
    bl.mkdir(parents=True)
    (bl / "bl_power").write_text(bl_power + "\n")
    calls = tmp_path / "calls"
    calls.write_text("")
    fake = tmp_path / "fakebin"
    fake.mkdir()
    (fake / "systemctl").write_text(f'#!/bin/sh\necho "$@" >> {calls}\n')
    (fake / "systemctl").chmod(0o755)
    rig, proc, fifo = start(tmp_path, GTS7XL_SHORT="suspend", GTS7XL_SETTLE="0.05",
                            EXTRA_PATH=str(fake))
    return rig, proc, fifo, calls


def finish(proc, fifo):
    fifo.close()
    assert proc.wait(timeout=10) == 0


def test_press_with_screen_on_suspends(tmp_path):
    rig, proc, fifo, calls = rig_with_suspend(tmp_path)
    fifo.write(press(100.0, 0.2))
    assert wait_for(lambda: calls.read_text() == "suspend\n"), (logged(rig), calls.read_text())
    assert rig.state() == ("1", "1")              # dark at once, before the suspend is done
    assert logged(rig) == ["display off", "suspending"]
    rig.success.write_text("1\n")                 # it slept; this press wakes it
    fifo.write(press(200.0, 0.2))
    assert wait_for(lambda: logged(rig)[-1] == "display on"), logged(rig)
    assert rig.state() == ("0", "0")
    assert calls.read_text() == "suspend\n"
    finish(proc, fifo)


def test_press_with_screen_dark_only_lights_it(tmp_path):
    rig, proc, fifo, calls = rig_with_suspend(tmp_path, bl_power="4")
    fifo.write(press(100.0, 0.2))
    assert wait_for(lambda: logged(rig) == ["display on"]), logged(rig)
    assert calls.read_text() == ""
    finish(proc, fifo)


def test_long_press_does_not_suspend(tmp_path):
    rig, proc, fifo, calls = rig_with_suspend(tmp_path)
    fifo.write(press(100.0, 3.5))
    assert wait_for(lambda: logged(rig) and logged(rig)[0].startswith("long press")), logged(rig)
    assert calls.read_text() == ""
    finish(proc, fifo)


def test_omarchy_image_enables_suspend():
    install = (ROOT / "arch" / "gts7xl-device" / "install.sh").read_text()
    assert "Environment=GTS7XL_SHORT=suspend" in install
