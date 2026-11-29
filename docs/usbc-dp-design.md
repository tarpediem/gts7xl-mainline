# USB-C video out (DisplayPort Alt Mode) on gts7xl

Status: proposal, 2026-11-29. Nothing of it is implemented. Goal: plug a USB-C to HDMI (or DP)
adapter and get a second screen in GNOME; unplug and it goes away.

## What we know

- Hardware probe (BOOT r29, `usbc_source_mode` 3, USB-C to HDMI adapter): the MAX77705
  firmware does Discover Identity, SVIDs and Modes by itself (VDM_INT 0x07), attaches as
  source, and our 5 V output powers the adapter. The replies were not read yet, so SVID
  0xff01 (DisplayPort) and the pin assignments are not confirmed.
- Stock: the kernel reads each reply with `GET_VDM_RESP` (0x4b) and sends Enter Mode, DP
  Status and DP Configure with `SET_VDM_REQ` (0x48) (vendor `max77705_alternate.c`). VDM_INT
  (0x05) bits 0-3: identity, SVIDs, modes, enter mode; PD_INT (0x04) bits 2-4: DP status,
  configure, attention (hot plug).
- Kernel (7.3.4): `CONFIG_DRM_MSM_DP`, `PHY_QCOM_QMP_COMBO`, `TYPEC`, `DRM_AUX_HPD_BRIDGE` are
  on. The combo PHY registers a typec switch and mux. `sm8250.dtsi` has `usb_1_qmpphy`
  (`orientation-switch`) and `mdss_dp`; the board enables neither and runs USB 2 only.
- Mainline reference for "firmware does PD, the kernel glues the display":
  `drivers/soc/qcom/pmic_glink_altmode.c` (`typec_switch_set`, `typec_mux_set`,
  `drm_aux_hpd_bridge_notify`).

## Stage 0 result (2026-11-29, USB-C to HDMI adapter, read only)

Mailbox `0x4b <id>` (id 1 identity, 2 SVIDs, 3 modes); reply at 0x51 is `0x4b, id, 2 bytes,
VDM header (LE), VDOs`.

- Identity: ACK (header 0xff008041), USB VID 0x0b05, PID 0x2003, modal operation supported.
- SVIDs: ACK (0xff008042), **0xff01 = DisplayPort**, no other SVID.
- Modes: ACK (0xff018043), capability 0x00000405: UFP_D, plug, signalling up to HBR3,
  **pin assignment C** (4 DP lanes, no USB 3 at the same time).

Stage 0 passed.

## Hub with PD charging (2026-11-29, read only)

A hub with HDMI, an internal SSD and USB-C PD input.

- Hub alone: we are the source (CCStat 2), USB 2 hubs enumerate, DisplayPort offered with pin
  assignments **C and D** (D = 2 DP lanes + USB 3). Draws about 1.9 A from the battery. The SSD
  did not appear (not investigated: possibly wired to the USB 3 side only, or power).
- Charger plugged into the hub (before the hub into the tablet): we are the **sink** (CCStat 1),
  USB role device, **no USB devices and no discovery at all** (replies all zero), so no video
  either. Input limit 3000 mA (Type-C), but charge current stays 450 mA because BC reads SDP.
- So a powered dock needs a PD data-role swap (we stay sink, become USB host and DFP), which
  the firmware does not do on its own here. That belongs to approach B (or a `SWAP_REQUEST`,
  opcode 0x37, experiment with the owner's approval). Approach A covers unpowered adapters.

## Stage 1 result (2026-11-29, kexec of r29 with the new DTB, not flashed)

- `mdss_dp` alone would defer the whole display: the chain needs a bridge at its end. The
  generic `dp-connector` (module `display_connector`) is enough for now.
- L18A 912 mV (stock) for the PHY core, L9A 1.2 V; data lanes 0-3.
- `card1-DP-1` appears (disconnected), DSI panel connected and enabled, nothing deferred,
  GPU bound, Wi-Fi OK; owner: internal screen normal, OTG keyboard works.
- Not checked: USB gadget networking with a PC.

Stage 1 passed.

## Stage 2 result (2026-11-29, BOOT r29, USB-C to HDMI adapter + monitor, by hand)

`tools/usbc-dp-enter.sh` (`SET_VDM_REQ` 0x48, bytes as the vendor), owner approved:

- Enter Mode `09 04 81 01 ff` -> ACK (reply 0x04 header 0xff018144), VDM_INT bit 3; the
  firmware asks DP Status by itself: VDO 0x0a (UFP_D connected, adapter enabled), PD_INT bit 2.
- DP Configure `0a 11 81 01 ff 06 04 00 00` (UFP_U as UFP_D, DP 1.3, pin C) -> ACK (reply
  0x11), PD_INT bit 3.
- Attention right after (PD_INT bit 4), reply 0x06 VDO 0x018a: **HPD high**, IRQ_HPD set.

Stage 2 passed: the whole USB-C side works. Stage 3 needs the driver to turn these into PHY
orientation/mux settings and `drm_aux_hpd_bridge_notify`.

## Stage 3 design (2026-11-29)

Found while reading the stock tree (`reference/live/live.dts`): two parts sit between the SoC and
the connector that the first proposal missed.

| Part | Stock | Mainline |
|---|---|---|
| PS5169 redriver on the SuperSpeed lanes, i2c14 0x28, enable tlmm 8 | `drivers/redriver/ps5169.c` | new `drivers/usb/typec/mux/ps5169.c`, modelled on `ptn36502.c`, register values from stock (gts7xl tuning 0x52=0x30, 0x5e=0x06) |
| AUX (SBU) switch: enable tlmm 10 active low, select tlmm 47 (high = flipped) | `dp_power.c` | existing `gpio-sbu-mux` |

Orientation: CC_STATUS0 bits 7:6 (1 = CC1, normal; 2 = CC2, flipped). Stock reads tlmm 65
instead; to compare on hardware.

Graph: `mdss_dp` -> `usb_1_qmpphy` -> PS5169 -> connector (child of charger@69, the HPD bridge);
connector SBU port -> `gpio-sbu-mux`.

Altmode logic: a pure state machine (`max77705_dp_sm.h`, tested on the host) and the glue
(`max77705_dp.c`), polled with the CC state once a second while we are the source:
SVIDs+Modes seen -> check ff01 and pin C -> Enter Mode -> DP Status -> Configure -> switch and
mux -> HPD from Attention / Status. Detach undoes everything. Pin C only; no replug, no DP
(e.g. adapter already entered before a kernel restart: replug).

## Stage 3 result (2026-11-29, kexec of r30, not flashed; HDMI adapter + monitor)

- PS5169 answers (chip ID 69 87); nothing deferred; internal panel, charging, Wi-Fi OK.
- Plugging the adapter: VBUS on, Enter Mode, "4 lanes, flipped plug" (CC status 0x8a), HPD
  high about 7 s after the attach; `card1-DP-1` connected, 3840x2160 active, owner sees a
  picture.
- HPD went low then high twice within 30 s (not explained yet).
- On battery the tablet draws about 1.4 A with the adapter and both screens.

Unplug: VBUS off, HPD low, lanes released, DSI unaffected. Replug the other way round (CC
status 0x4a, "normal plug", AUX select low): same sequence, `card1-DP-1` connected again.

4K at 30 Hz only with this adapter (TV accepts 4K60): DPCD 1.4, HBR2, but the adapter reports
2 lanes (`max_lanes=4` on our side, `lane_count=2` after reading it; both lanes train on the
first try, no fallback). 2 x 5.4 Gbit/s fits 4K30, 1440p60 or 1080p120. A 4-lane adapter would
be needed to verify 4K60.

On the flashed BOOT (r30): GNOME extends onto the TV (gdctl: DSI-1 and DP-1, two logical
monitors), 1920x1080 at 120 Hz; the GPU comes up. On battery about 1.5 A with both screens.

To check: suspend, boot with the adapter in, the
desktop after a real flash (no GPU under kexec).

## Approaches

| | What | For | Against |
|---|---|---|---|
| **A (recommended)** | A small driver next to the charger driver, modelled on `pmic_glink_altmode`: talks VDM through the mailbox, drives the PHY switch/mux and the HPD bridge | Smallest path to a picture; no typec port class needed | Board-specific; would be rewritten for upstream |
| B | The full typec port driver of `max77705-usbc-pd-design.md` section 3, with the DisplayPort altmode class | Upstreamable; also the base for 9 V PD | Much larger before anything shows |

Proposal: A first, to prove the display path; B later if it is worth upstreaming.

## Stages (each ends with a check; stop if it fails)

0. **Read the replies** (`GET_VDM_RESP`, from user space, nothing configured): SVID 0xff01 and
   pin assignments. Check: the adapter offers DisplayPort. Owner: plug the adapter.
1. **DT and PHY**: enable `usb_1_qmpphy` (orientation-switch, mode-switch) and `mdss_dp` with
   the graph to a connector node. Check on a test boot: panel, touch, **USB gadget networking
   and OTG keyboard still work** (this is the debug path), no new errors.
2. **Enter Mode + Configure by hand** (mailbox `SET_VDM_REQ`; new writes, owner approval).
   Check: the firmware reports Enter Mode and DP Configure done.
3. **Driver**: on attach: orientation -> switch; enter mode, status, configure -> mux (DP pin
   assignment); HPD from DP status/attention -> `drm_aux_hpd_bridge_notify`; detach undoes
   everything. Check: `modetest` shows a connected DP connector with modes.
4. **Desktop**: GNOME shows the second screen; plug/unplug several times; suspend with the
   adapter plugged; battery drain noted (the adapter is powered from the battery).
5. Tests for the guards, package r30, owner flash, README/site.

## Risks

- Stage 1 changes the USB PHY that the debug network and OTG use. Test by kexec first; RECOVERY
  (r15) stays as the fallback for a flash.
- Display tests under kexec are unreliable (the GPU does not survive kexec): stages 3-4 may
  need a flashed BOOT.
- The internal DSI panel shares the display controller; a mistake can blank the tablet screen
  until reboot.
- An HDMI adapter usually takes all four lanes (no USB 3 at the same time).
- Unknown: whether the firmware accepts our Enter Mode, and orientation handling with CCPinStat.

No time estimate: stages 1 and 3 are new ground for this port.

## Writes that need the owner's approval

`SET_VDM_REQ` (0x48): Discover replies are read-only; Enter Mode, DP Status and DP Configure
are new writes to the USB-C firmware (E8 in `max77705-usbc-pd-design.md`). No PMIC charger
register is touched beyond what r29 already does.
