#!/usr/bin/env python3
"""Extract the video core (Venus, VPU 2.0 / IRIS2) firmware from the stock firmware.

usage: tools/extract-venus.py BL_<...>.tar.md5 OUTDIR
       tools/extract-venus.py --non-hlos NON-HLOS.bin OUTDIR

BL tar -> NON-HLOS.bin.lz4 (lz4 -dc) -> FAT16 image -> /image/venus.{mdt,b00..b19}
-> OUTDIR/venus.mbn (tools/pil-squash.py logic). Read only; nothing talks to the tablet.

venus.mbn is signed by Samsung/Qualcomm for this device: keep OUTDIR out of git (build/ is
ignored) and install it on the tablet as
/lib/firmware/qcom/sm8250/samsung/gts7xl/venus.mbn (firmware-name in the DTS).

The FAT reader is the one of tools/extract-gpu-zap.py.
"""
import importlib.util
import subprocess
import sys
import tarfile
from pathlib import Path

HERE = Path(__file__).resolve().parent


def load(name: str, file: str):
    spec = importlib.util.spec_from_file_location(name, HERE / file)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def main() -> int:
    args = sys.argv[1:]
    if len(args) == 3 and args[0] == "--non-hlos":
        img = Path(args[1]).read_bytes()
    elif len(args) == 2:
        with tarfile.open(args[0]) as t:
            lz = t.extractfile("NON-HLOS.bin.lz4").read()
        img = subprocess.run(["lz4", "-dc"], input=lz, capture_output=True, check=True).stdout
    else:
        sys.exit(__doc__)
    out = Path(args[-1])
    out.mkdir(parents=True, exist_ok=True)
    out.chmod(0o700)

    fat = load("extract_gpu_zap", "extract-gpu-zap.py")
    files = fat.fat_files(img, "image", "venus.")
    if "venus.mdt" not in files:
        sys.exit("no image/venus.mdt in NON-HLOS")
    split = out / "split"
    split.mkdir(exist_ok=True)
    for n, data in files.items():
        (split / n).write_bytes(data)

    squash = load("pil_squash", "pil-squash.py")
    return squash.main(str(split / "venus.mdt"), str(out / "venus.mbn"))


if __name__ == "__main__":
    sys.exit(main())
