# Boot, shutdown and charging screens

`gts7xl-bootanim` plays H.264 straight on the panel through KMS, with no splash daemon.

| Command | Started by | Shows |
|---|---|---|
| `play` | `gts7xl-bootanim.service` | intro, then the loop until KWin asks for the display (`kwin-bootanim.conf`) |
| `stop` | `gts7xl-offanim.service` | wallpaper to bird, then down to black (`gts7xl-offanim-end.service`) |
| `charge` | `gts7xl-charge.target` | the bird lit up to the battery level; hold Power to start |

`gts7xl-charge-generator` picks the charging screen when the bootloader says `charger` and the
last stop was a real power off (`gts7xl-off-mark.service`). `rebutos-ksplash/` keeps the same
picture up while Plasma loads.

The media are not in the repository. From a 2800x1752 wallpaper `wall.jpg`:

    uv run --script anim.py anim.mp4 1 tablet
    ffmpeg -i wall.jpg -vf scale=2800:1752:out_color_matrix=bt601:out_range=tv,format=nv12 -f rawvideo end.nv12
    ./digits.py CaveatBrush.ttf digits.bin

`off.mp4` is the loop of `anim.mp4` followed by its intro, backwards and three times faster, with a
key frame where the second part starts. Everything goes to `/usr/share/gts7xl-bootanim`, with the
wallpaper as `wallpaper.jpg`; the build line of the player is at the top of its source.

The particle positions in `anim.py` follow the bright parts of our wallpaper: another picture needs
other thresholds.

`gts7xl.text` on the kernel command line is meant to keep the text console, `gts7xl.nocharge` to skip
the charging screen (neither tried yet).
