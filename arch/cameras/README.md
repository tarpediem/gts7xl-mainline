# Cameras in the applications

| File | Where | What |
|---|---|---|
| `60-gts7xl-cameras.conf` | `/etc/wireplumber/wireplumber.conf.d/` | names of the three cameras |
| `libcamera.conf` | `/etc/systemd/user/{pipewire,wireplumber}.service.d/` | software ISP on the CPU, our plugin first |
| `pipewire-1.6.12-libcamera-gts7xl.patch` | PipeWire source (MIT) | picture turned with the screen, also while filming; no size that would be cropped |
| `gts7xl-screen-rotation.c`, `.service` | `/usr/local/bin/`, `/etc/systemd/user/` | writes the rotation of the screen for the plugin |
| `gts7xl-camera`, `org.gts7xl.Camera.desktop` | `/usr/local/bin/`, `/usr/share/applications/` | photo and video app, grown from [JeyKul](https://github.com/JeyKul/gts7xl-mainline)'s (MIT): shutter, H.264 video with sound (Venus), self-timer, grid, tap to focus, turns with the screen |
| `build.sh` | on the tablet | builds the plugin and the small program |

Needs `pipewire-libcamera`, `gst-plugin-libcamera`, `gst-plugin-gtk4`, `gst-plugins-good`, `gst-libav` (AAC), and `gts7xl-still` from the same repository for the photos. The built plugin goes to
`/usr/local/lib/spa-0.2/libcamera/`. When it cannot load (new libcamera), PipeWire takes its own, without the rotation.
