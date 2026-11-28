# gts7xl-mainline (RebutOS)

Mainline Linux on the Samsung Galaxy Tab S7+ 5G (SM-T976B, Qualcomm SM8250, codename
`gts7xl`): kernel 7.3.4, Omarchy (Arch Linux ARM) with GNOME for the touch screen.
postmarketOS was used for the bring-up.

The story, photos and a porting guide: <https://chezmoicamarche.info/rebutos/en/>
([français](https://chezmoicamarche.info/rebutos/)).

This repository holds the tooling, notes and runbooks. The kernel and the postmarketOS
packages live in two companion repositories:

- Kernel: [tarpediem/gts7xl-linux](https://github.com/tarpediem/gts7xl-linux), branch
  `gts7xl` (patches on top of the stable tag `v7.3.4`).
- pmaports: [tarpediem/gts7xl-pmaports](https://github.com/tarpediem/gts7xl-pmaports),
  branch `gts7xl` (`device-samsung-gts7xl` and `linux-samsung-gts7xl`, which carries the
  kernel patches).

Status: usable daily-tinkering state, still a bring-up project. Expect rough edges.

## What works

On the installed kernel:

- Display: 2800x1752 OLED, DRM panel driver for the Samsung S6TUUM3 (AMSA24VU01, DSC).
- Multi-touch (ST FTS1BA90A) and S Pen (pressure, tilt, hover, button, eraser).
- Wi-Fi 6 and Bluetooth (QCA6390).
- GPU Adreno 650: OpenGL ES and Vulkan through Mesa (freedreno, turnip).
- Hardware video decoding (Venus): H.264 and HEVC at 2800x1752.
- Audio: the four speakers (volume capped, no Samsung speaker protection) and the
  microphones.
- Battery and charging (MAX77705): 80 % cap, limits below Samsung's, power-off when the
  battery is critical.
- Sensors through the sensor DSP: screen rotation; cover magnets and buttons.
- UFS storage, USB networking, Waydroid with the Play Store.

## Partly

- Suspend: works when the kernel is booted without `cpuidle.off=1` (tested by kexec, RTC and
  power key wake). The installed boot image still has that option.
- Rear camera: detected and powered, no picture yet.
- Compass reads values; the light sensor is not found.
- USB host: the role switch is in place, OTG adapters are not detected yet.

## Not yet

- USB host devices and video out over USB-C, 9 V fast charging (USB Power Delivery).
- Front and ultra-wide cameras (no Linux driver for those sensors).
- 5G modem, fingerprint reader.
- Sending the patches upstream.

## Safety

- Only **BOOT**, **RECOVERY** and **USERDATA** are written (and VBMETA if needed). Never the
  bootloader, EFS or modem partitions. Back up EFS and modem before anything else.
- Linux boots from BOOT and lives in USERDATA, so Android is gone until you flash the stock
  images back. RECOVERY keeps a known-good Linux image as a fallback.
- An unlocked bootloader is required, which trips Knox and wipes the device when you
  unlock it.
- No warranty of any kind. You can brick or damage your device. Read the runbooks fully
  before running anything.

## Build and flash

1. Read `docs/runbooks/first-flash.md` (prerequisites, what gets flashed and why, how to
   recover) and do the first boot from RECOVERY, which leaves Android untouched.
2. Build the kernel and the postmarketOS image with pmbootstrap using the `gts7xl` branch of
   gts7xl-pmaports. The boot images are made with the shim in `tools/shim/` (needs the stock
   boot and recovery images from the stock firmware in `build/stock/`).
3. Flash with `tools/flash.sh` (heimdall, Download Mode).
4. Root filesystem on USERDATA: `docs/runbooks/rootfs-on-userdata.md`; the Omarchy image is
   built by `tools/build-omarchy-rootfs.sh` and written with `tools/write-userdata.sh`.
5. For later iterations without reflashing, see `docs/runbooks/iterate-over-usb.md`.

Proprietary firmware (GPU zap shader, DSPs, video codec) comes from your own device's stock
firmware and is not part of these repositories.

`NOTES.md` is the build and flash log (newest at the bottom), `reference/` has the stock
device tree extracted from the stock firmware, and `tests/` has the checks run before each
flash.

## Credits

The boot shim is based on boot/shim from
[steamos-tabs7](https://github.com/Iamtianyuyang/steamos-tabs7) (GPL-2.0).

## License

GPL-2.0-only, see `LICENSE`. The kernel patches follow the Linux kernel licensing.
`tools/keys/testkey_rsa4096.pem` is the public AOSP AVB test key.
