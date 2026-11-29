"""gts7xl-rtc-offset: wall time rebuilt from the read-only PMIC RTC counter."""
import os
import subprocess
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "arch/gts7xl-device/files/gts7xl-rtc-offset"
NOW_1970 = 19000
REAL = 1_796_000_000


def run(tmp_path, verb, now, rtc, offset=None, clock_mtime=None):
    (tmp_path / "since_epoch").write_text(f"{rtc}\n")
    off = tmp_path / "state" / "rtc-offset"
    if offset is not None:
        off.parent.mkdir(exist_ok=True)
        off.write_text(f"{offset}\n")
    clock = tmp_path / "clock"
    if clock_mtime is not None:
        clock.touch()
        os.utime(clock, (clock_mtime, clock_mtime))
    log = tmp_path / "date.log"
    bindir = tmp_path / "bin"
    bindir.mkdir(exist_ok=True)
    fake = bindir / "date"
    fake.write_text(f'#!/bin/sh\n[ "$1" = -s ] && echo "$2" >> {log} && exit 0\necho {now}\n')
    fake.chmod(0o755)
    env = dict(os.environ, PATH=f"{bindir}:{os.environ['PATH']}",
               RTC=str(tmp_path / "since_epoch"), STATE=str(off), CLOCK=str(clock))
    subprocess.run(["sh", str(SCRIPT), verb], env=env, check=True)
    return (log.read_text().split() if log.exists() else []), (off.read_text().strip() if off.exists() else None)


def test_load_uses_rtc_plus_offset(tmp_path):
    sets, _ = run(tmp_path, "load", NOW_1970, rtc=5000, offset=REAL - 4000, clock_mtime=REAL)
    assert sets == [f"@{REAL + 1000}"]


def test_load_never_goes_before_last_known_time(tmp_path):
    # RTC counter restarted (battery fully drained): the offset is stale.
    sets, _ = run(tmp_path, "load", NOW_1970, rtc=10, offset=REAL - 90_000, clock_mtime=REAL)
    assert sets == [f"@{REAL}"]


def test_load_never_moves_the_clock_back(tmp_path):
    sets, _ = run(tmp_path, "load", REAL + 500, rtc=10, offset=REAL - 10, clock_mtime=REAL)
    assert sets == []


def test_save_writes_offset(tmp_path):
    _, off = run(tmp_path, "save", REAL, rtc=7000)
    assert off == str(REAL - 7000)


def test_save_ignores_an_unset_clock(tmp_path):
    _, off = run(tmp_path, "save", NOW_1970, rtc=7000, offset=123)
    assert off == "123"
