<p align="center">
  <img src="docs/media/banner.jpg" alt="RebutOS: a phoenix rising from a pile of e-waste" width="100%">
</p>

<h1 align="center">RebutOS · gts7xl-mainline</h1>

<p align="center"><em>e-waste, rebooted</em></p>

<p align="center">
  <img src="https://img.shields.io/badge/Linux-7.3.11%20mainline-ff4fc3" alt="Linux 7.3.11 mainline">
  <img src="https://img.shields.io/badge/SoC-Snapdragon%20865-22d3ee" alt="Snapdragon 865">
  <img src="https://img.shields.io/badge/GPU-Adreno%20650%20%C2%B7%20freedreno-a855f7" alt="Adreno 650, freedreno">
  <img src="https://img.shields.io/badge/userland-Arch%20ARM%20%2B%20KDE%20Plasma-facc15" alt="Arch Linux ARM and KDE Plasma">
  <img src="https://img.shields.io/badge/license-GPL--2.0-555" alt="GPL-2.0">
</p>

<p align="center">
  <a href="https://chezmoicamarche.info/rebutos/en/"><strong>Story, videos and porting guide →</strong></a>
  &nbsp;·&nbsp;
  <a href="https://chezmoicamarche.info/rebutos/">en français</a>
</p>

<p align="center">
  <a href="https://chezmoicamarche.info/rebutos/en/#film"><img src="docs/media/film.webp" alt="RebutOS, the film: the tablet rises from the junkyard, comes apart, and the phoenix leaves the screen" width="800"></a><br>
  <a href="https://chezmoicamarche.info/rebutos/en/#film"><strong>▶ Watch the film (50 s, with sound)</strong></a>
  &nbsp;·&nbsp;
  <a href="https://youtu.be/JS3u4KTcJzQ">on YouTube</a> (<a href="https://youtu.be/pmCFK53MdSQ">en français</a>)<br>
  <sub>3D written as code with Claude, music by ElevenLabs. Desktop screens are real captures; the tablet's insides are a reconstruction.</sub>
</p>

Mainline Linux on the Samsung Galaxy Tab S7+ 5G (SM-T976B, Qualcomm SM8250, codename
`gts7xl`): kernel 7.3.11, Arch Linux ARM with KDE Plasma (Plasma Mobile available).
postmarketOS was used for the bring-up; Omarchy with GNOME came next (most photos below).

<table>
  <tr>
    <td width="50%"><img src="docs/media/tablet.webp" alt="The tablet running GNOME"><br><sub>GNOME on the tablet (earlier setup)</sub></td>
    <td width="50%"><img src="docs/media/fastfetch.webp" alt="fastfetch with the RebutOS phoenix"><br><sub>fastfetch and the phoenix</sub></td>
  </tr>
  <tr>
    <td><img src="docs/media/apps.webp" alt="GNOME app grid"><br><sub>App grid, Android apps included</sub></td>
    <td><img src="docs/media/waydroid.webp" alt="Android running in Waydroid"><br><sub>Android in Waydroid</sub></td>
  </tr>
  <tr>
    <td><img src="docs/media/keyboard.webp" alt="On-screen keyboard over the project page in Firefox"><br><sub>On-screen keyboard</sub></td>
    <td valign="middle" align="center"><sub>Photos of the real screen, taken by hand.<br>The banner is an AI-generated illustration.</sub></td>
  </tr>
</table>

This repository holds the tooling, notes and runbooks. The kernel and the postmarketOS
packages live in two companion repositories:

- Kernel: [tarpediem/gts7xl-linux](https://github.com/tarpediem/gts7xl-linux), branch
  `gts7xl-7.3.11` (patches on top of the stable tag `v7.3.11`).
- pmaports: [tarpediem/gts7xl-pmaports](https://github.com/tarpediem/gts7xl-pmaports),
  branch `gts7xl` (`device-samsung-gts7xl` and `linux-samsung-gts7xl`, which carries the
  kernel patches).

<p align="center">
  <img src="docs/media/boot.webp" alt="Boot animation: a phoenix of sparks comes out of embers, shines, and burns down again" width="640"><br>
  <sub>The boot and shutdown animation, as rendered. Same bird for the charging screen (<a href="arch/boot-splash/">how it works</a>).</sub>
</p>

Status: usable daily-tinkering state, still a bring-up project. Expect rough edges.

## What works

On the installed kernel:

- Display: 2800x1752 OLED, DRM panel driver for the Samsung S6TUUM3 (AMSA24VU01, DSC).
- Multi-touch (ST FTS1BA90A) and S Pen (pressure, tilt, hover, button, eraser, palm
  rejection).
- Wi-Fi 6 and Bluetooth (QCA6390).
- GPU Adreno 650: OpenGL ES and Vulkan through Mesa (freedreno, turnip).
- Hardware video decoding (Venus): H.264 and HEVC at 2800x1752.
- Video out over USB-C (DisplayPort Alt Mode): a second screen in KDE through an HDMI
  adapter (both plug orientations), or a USB-C monitor that charges the tablet, with its
  USB touchscreen ([design](docs/usbc-dp-design.md)).
- The three cameras (rear with its focus motor, ultrawide, front) through libcamera, with
  [JeyKul](https://github.com/JeyKul/gts7xl-mainline)'s drivers, a photo and video app
  grown from his (`arch/cameras/`), and in the
  other applications through PipeWire (video calls in Signal). Colours are not tuned,
  photos are at half the sensor's resolution, no flash.
- Boot and shutdown animation, and a charging screen when the tablet is off.
- KDE Plasma desktop, Plasma Mobile session, power profiles (tuned-ppd).
- Audio: the four speakers (clean up to full scale since kernel r40, software EQ; amplifier gain kept low because Samsung's speaker
  protection is only experimental, see `tools/son-dsp.sh`) and the microphones.
- Battery and charging (MAX77705): 80 % cap, up to 2.1 A on a wall charger (within Samsung's limits), power-off when the
  battery is critical.
- Sensors through the sensor DSP: screen rotation; cover magnets and buttons.
- UFS storage, USB networking, Waydroid with the Play Store.
- USB host (OTG): a keyboard through an adapter is detected and powered when plugged.
- Suspend (s2idle): the power key puts the tablet to sleep and wakes it. No automatic
  suspend on idle or cover yet; the screen does not lock on resume.

## Partly

- Compass reads values; the light sensor is not found.

## Not yet

- 9 V fast charging (USB Power Delivery). Video through a powered USB-C hub is untested.
- 5G modem, fingerprint reader.

Wi-Fi model (SM-T970)? See [JeyKul/gts7xl-mainline](https://github.com/JeyKul/gts7xl-mainline), an
independent port that is further along (fingerprint, auto-brightness, fast charging) and has ready-made
images. It does not cover the 5G model; this repository does.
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
4. Root filesystem on USERDATA: `docs/runbooks/rootfs-on-userdata.md`; the Arch + KDE image
   is built by `tools/build-kde-rootfs.sh` (the older Omarchy one by
   `tools/build-omarchy-rootfs.sh`) and written with `tools/write-userdata.sh`.
5. For later iterations without reflashing, see `docs/runbooks/iterate-over-usb.md`.

Proprietary firmware (GPU zap shader, DSPs, video codec) comes from your own device's stock
firmware and is not part of these repositories.

`NOTES.md` is the build and flash log (newest at the bottom), `reference/` has the stock
device tree extracted from the stock firmware, and `tests/` has the checks run before each
flash.

## Credits

[JeyKul/gts7xl-mainline](https://github.com/JeyKul/gts7xl-mainline): the drivers for the three
cameras (authorship kept in the kernel commits) and the base of the camera app.

The boot shim is based on boot/shim from
[steamos-tabs7](https://github.com/Iamtianyuyang/steamos-tabs7) (GPL-2.0).

## License

GPL-2.0-only, see `LICENSE`. The kernel patches follow the Linux kernel licensing.
`tools/keys/testkey_rsa4096.pem` is the public AOSP AVB test key.
