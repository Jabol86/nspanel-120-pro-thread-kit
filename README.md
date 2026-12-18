# NSPanel Pro Gen1: Thread router + MQTT sensors

This kit converts the built-in radio of a Sonoff NSPanel Pro **Gen1** (Silicon Labs EFR32MG21A020F768IM32; only the chip is verified, the module part number is unknown) from Zigbee into a **Thread router** (OpenThread FTD),
and adds MQTT sensors for Home Assistant to the panel: light, proximity and diagnostics.

> **This is Thread, not Matter.** The panel becomes a router in your Thread network. Matter on this chip is not possible.

## ⚠️ Warning: this code is not safe and not fully tested

- **The code was written by the author with AI help** (Claude, Anthropic): the author built and tested it on their own panels, and the AI helped write it. A large part of the scripts and the documentation was produced with AI involvement. It has had no independent review or audit.
- **`install.py` is only lightly tested.** All stages (`Check`, `Probe`, `Flash`, `Join`, `Sensors`) were run once, end to end, on a single panel from Windows, followed by a reboot test (autostart, radio and sensors came back on their own). That panel was **already converted** (its radio already ran the Thread firmware), so the case of a panel that still runs the factory Zigbee firmware (entering the bootloader through EZSP) was **not** tested through the installer; the same steps had been done by hand earlier on four panels. On Linux (Debian, Python 3.11, in a container) only `Check`, the dependency install and read-only radio access were tested. macOS was not tested at all.
- **There is no warranty.** Everything is provided "as is", at your sole risk. The author and the AI are not responsible for damaged hardware, lost data, a lost warranty or a broken network.
- **You can brick the panel.** Flashing the radio firmware, changing `/vendor` and installing an autostart are changes to the system. A mistake can leave the radio unreachable, and without access to the reset/SWD lines recovery can be impossible. Before you start, save the state of the panel and have a fallback plan.
- **The code does risky things by design:** it disables the Sonoff stack, uses `su`, works over ADB without authentication (port 5555) and stores the broker credentials in a file on the panel.
- **Do not run anything you have not read.** Read the scripts (`install.py`, `panel/*.sh`, `tools/*.py`) and check the sums in `firmware/SHA256SUMS.txt` before you flash anything. The firmware is a binary that is hard to verify; see "Build the firmware yourself" below if you want certainty.
- Do not use this on a panel you depend on (alarm, heating) until you have checked the behaviour on a test panel.
- This project is not affiliated with Sonoff/ITEAD, Silicon Labs or Nabu Casa. Names belong to their owners.

## Technical warnings (read before you start)

- The kit was verified **only on four Gen1 panels from one batch**. Another hardware revision may have different pins or a different bootloader.
  That is why the `Probe` stage blocks flashing if the pins or the bootloader do not match.
- You flash the radio firmware at your own risk. With wrong pins the radio goes silent and, without reset and SWD lines, cannot be brought back to the bootloader.
- After the conversion **the panel's Zigbee stops working** (the radio becomes Thread). Do not use this if you use the panel as a Zigbee router.
- The panel needs a working `su` (userdebug build) and ADB over the network (port 5555). The kit changes nothing in the panel's security beyond what is described below.
- The stages are separate, and every stage that changes something requires typing a confirmation word.

## Root and a debloated panel (required)

The kit **requires root on the panel** and does not provide it. Without root you cannot reach the radio port (`/dev/ttyS5`), flash the firmware, disable the Sonoff stack or install the autostart.

- The author got root and ADB over the network with the project **nspanel_pro_roottool_apk**: https://github.com/seaky/nspanel_pro_roottool_apk . This kit does not contain that tool, does not install it and is not affiliated with it. If you want the same route, read its description and code; using it is at your own risk (it is a separate project with its own dangers).
- **The panel must be debloated**: the factory Sonoff launcher removed and your own launcher installed in its place, following the instructions available in the repository above. The kit assumes the panel is in that state and does not do it for you. It was not tested on a panel with the factory software.
- **The Sonoff apps and the NSPanel Pro Tools app should be removed** from the panel (following the same instructions). By design the script still tries to disable them (`pm disable-user`) to free the radio port while it works. If they are already gone, that step does nothing. How the script behaves on a panel where they are already removed has not been verified.
- After the conversion always check that `su` still works (see below).
- Check by hand before you start:

```
adb connect <IP>:5555
adb -s <IP>:5555 shell su -c id
```

  A result with `uid=0(root)` means you can continue. An error or a missing `su` means this kit will not work on that panel. The `Check` stage does the same automatically.
- Root and unauthenticated ADB lower the security of the panel. Keep the panels in a trusted network and never expose port 5555 outside it.

## Requirements

- Windows, Linux or macOS, with `adb` in PATH (Android platform-tools) and Python 3.11+ in PATH. On Debian/Ubuntu also `python3-venv`. On Windows run it from PowerShell, Command Prompt or Windows Terminal (not Git Bash/mintty, where hidden password input does not work).
- A debloated panel (see the section on root). For the light and proximity sensors, an app that uses them must be running on the panel (otherwise Android does not report their readings).
- The panel in the same network, ADB over the network: `adb connect <IP>:5555` must work.
- Home Assistant with the Thread integration (to get the dataset) and an MQTT broker (for the sensors).

## Usage

Run from the kit folder. `<IP>` is the address of your panel. Use `python` (Windows) or `python3` (Linux/macOS).

```
python install.py --panel-ip <IP> --stage Check
python install.py --panel-ip <IP> --stage Probe
python install.py --panel-ip <IP> --stage Flash
python install.py --panel-ip <IP> --stage Join
python install.py --panel-ip <IP> --stage Sensors
```

`--stage All` does everything in order, but it is better to go stage by stage and look at the result of each.

| Stage | What it does | Permanent change? |
|---|---|---|
| `Check` | checks root, the radio port, the Sonoff stack, and whether the light sensor is visible | no |
| `Probe` | disables, until reboot, the app that uses the radio and the Zigbee daemon, enters the bootloader, checks for version 1.12 and uploads the pin probe. Expected result: `NSPROBE OK RX=PD0 TX=PD1`. Needs the word `PROBE` typed | **yes: uploading the probe replaces the factory Zigbee firmware** (not included in this kit). The probe cannot brick the radio, it always returns to the bootloader |
| `Flash` | flashes the OpenThread firmware and, on success, permanently disables the Sonoff daemon (backup: `run.sh.nspanel-orig`). Needs the word `FLASH` typed | **yes** |
| `Join` | sends the TLV dataset to the radio, starts Thread and waits for the router/child role | dataset stored in the radio's memory |
| `Sensors` | asks for the panel name and broker details, deploys the sensors and (after confirmation, the word `AUTOSTART`) the autostart | files in `/data/local/nspanel_light` and in `run.sh` |

**Never skip the probe.** If the result is not `NSPROBE OK RX=PD0 TX=PD1`, do not flash the firmware.

**The point of no return for Zigbee is the probe upload**, not the Flash stage: once the probe is on the radio, the factory Zigbee firmware is gone and this kit cannot bring it back. If the bootloader check fails, nothing has been uploaded yet.

### Thread dataset (Join stage)

In HA: Settings → Devices & services → Thread → your network → show credentials and copy the TLV (plain hex).
The TLV contains the network key. The script reads it as a hidden field, passes it to the radio through an environment variable and stores nothing.
Do not paste the TLV into chats, issues or logs.

### MQTT sensors (Sensors stage)

They create a device "NSPanel <name>" in HA (MQTT discovery):

- **Light sensor** (`sensor.nspanel_<name>_illuminance`, lx): median of 3 samples, published only on a real change (≥ max(6 lx, 4%)), not more often than every 2 s, heartbeat every 5 min.
- **Proximity** (`sensor.nspanel_<name>_proximity`): the raw sensor value for automations (`numeric_state`), with a change threshold and a rate limit.
- **Status** (diagnostic category): Thread role, neighbors, children, best RSSI, IP packet loss, Wi-Fi (RSSI, AP, channel), boot time, load, swap. Published with hysteresis so that the HA database is not flooded.

The broker credentials go only to the file `/data/local/nspanel_light/cfg/mosquitto_pub` on the panel (mode 600). The script does not store them on the computer's disk.
While `Probe`, `Flash` and `Join` talk to the radio, the installer creates `/data/local/nspanel_light/no_uart` so that the status daemon leaves the radio port alone, and removes it once the Thread firmware is confirmed running. If you talk to the radio with your own tools, create that file yourself first.

**Re-flashing an already converted panel** (for example with a newer firmware) works with the same `Probe` and `Flash` stages: the installer enters the bootloader with the OpenThread CLI command `reset bootloader`.

## What changes on the panel

- `/vendor/bin/siliconlabs_host/run.sh`: replaced with a version that does not start the Sonoff stack (backup: `run.sh.nspanel-orig`), and after `Sensors` it also starts the sensor daemon.
- The factory `/system/bin/rootsudaemon.sh` is not touched.

### Undo

- Sonoff stack: `panel/restore_sonoff_zstack.sh` (as root), then reboot. The radio will still run the Thread firmware, so Zigbee only comes back after flashing a Zigbee (EZSP) firmware for this radio yourself; it is not part of this kit and this was never tested.
- Sensors: delete `/data/local/nspanel_light` on the panel (the autostart starts the daemon only if that file exists).

## Contents

| Path | Purpose |
|---|---|
| `install.py` | the staged installer (cross-platform) |
| `firmware/` | Thread firmware (`nspanel_ot_ftd_v2_flash.gbl`), pin probe, SHA256 sums |
| `tools/` | UART→TCP bridge, XMODEM, OpenThread CLI console, GBL tools |
| `panel/` | scripts that run on the panel (disabling the Sonoff stack, sensor daemons, autostart) |
| `source/` | firmware sources and manifests for Nabu Casa's silabs-firmware-builder |

## Hardware parameters (do not change)

- Radio UART: RX = PD0, TX = PD1, 115200, no RTS/CTS. Port in Android: `/dev/ttyS5`.
- Bootloader: Gecko Bootloader v1.12.00, application from 0x4000, NVM3 0xB4000–0xBE000.
- Antenna `SL_RAIL_ANTENNA_1`, power 9–10 dBm.
- The radio has no reset line controlled from the SoC.

## Crash-loop protection (in the firmware)

The firmware counts only hardware failures (watchdog, crash, flash, fatal, fault). Three failures within 120 s of start-up switch the radio to the bootloader;
after 120 s of stable operation the counter is cleared. The CLI command `nspguard` shows the state.

## Build the firmware yourself

The ready-made firmware (`firmware/*.gbl`) is included in this repository for convenience, but **you do not have to trust it: you can build it yourself** from the sources in `source/`, and compare the result with `firmware/SHA256SUMS.txt` (the checksums may differ if your toolchain version differs; check the manifests for the versions used).

In the container `ghcr.io/nabucasa/silabs-firmware-builder:latest`, copy the builder repo with the files from `source/src/*` and `source/manifests/nspanel` added:

```
python3 -m tools.build_project --manifest manifests/nspanel/nspanel_ot_ftd.yaml --output gbl --output-dir /tmp/a --build-dir /tmp/b
python tools/gbl_to_prog.py <in.gbl> <out.gbl>
python tools/gblinfo.py <out.gbl>
```

Run the build inside the container's own filesystem (on a directory mounted from Windows `slc` hits a time limit).

## Security

ADB over the network on the panel is open without authentication (this is the result of installing the root tool, see above). Consider disabling it when you finish.

## Status of the kit

The probe, flashing and Thread-joining steps are based on a procedure first done by hand on four panels. `install.py`, which automates them,
was run end to end once, on one panel that already ran the Thread firmware (see the warning at the top). The path from a **factory Zigbee** radio (entering the bootloader through EZSP) is the part that has not been exercised through the installer. Treat the first run on a new panel with care and watch the result of every stage.

## License and credit

MIT License, see `LICENSE`. Use it however you like, but keep the copyright notice and please credit the author (pnaklicki) when you reuse or redistribute it.

The license covers the author's own code and documentation. The compiled firmware is built from components with their own licenses (Silicon Labs Simplicity SDK, OpenThread, and Nabu Casa's silabs-firmware-builder and watchdog extension); they are not covered by the MIT license above, and if you redistribute the firmware you must comply with their terms.
