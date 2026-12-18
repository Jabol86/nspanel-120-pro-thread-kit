# NSPanel Pro Gen1: Thread router + MQTT sensors

This kit converts the built-in radio of a Sonoff NSPanel Pro **Gen1** (Silicon Labs EFR32MG21A020F768IM32; only the chip is verified, the module part number is unknown) from Zigbee into a **Thread router** (OpenThread FTD),
and adds MQTT sensors for Home Assistant to the panel: light, proximity and diagnostics.

> **This is Thread, not Matter.** The panel becomes a router in your Thread network. Matter on this chip is not possible.

## ⚠️ Warning: this code is not safe and not fully tested

- **The code was written by the author with AI help** (Claude, Anthropic): the author built and tested it on their own panels, and the AI helped write it. A large part of the scripts and the documentation was produced with AI involvement. It has had no independent review or audit.
- **`install.ps1` has not been tested end to end** on a live panel. The individual steps were run by hand on four panels, but the script as a whole was not.
- **There is no warranty.** Everything is provided "as is", at your sole risk. The author and the AI are not responsible for damaged hardware, lost data, a lost warranty or a broken network.
- **You can brick the panel.** Flashing the radio firmware, changing `/vendor` and installing an autostart are changes to the system. A mistake can leave the radio unreachable, and without access to the reset/SWD lines recovery can be impossible. Before you start, save the state of the panel and have a fallback plan.
- **The code does risky things by design:** it disables the Sonoff stack, uses `su`, works over ADB without authentication (port 5555) and stores the broker credentials in a file on the panel.
- **Do not run anything you have not read.** Read the scripts (`install.ps1`, `panel/*.sh`, `tools/*.py`) and check the sums in `firmware/SHA256SUMS.txt` before you flash anything. The firmware is a binary that is hard to verify; see "Build the firmware yourself" below if you want certainty.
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

```powershell
adb connect <IP>:5555
adb -s <IP>:5555 shell su -c id
```

  A result with `uid=0(root)` means you can continue. An error or a missing `su` means this kit will not work on that panel. The `Check` stage does the same automatically.
- Root and unauthenticated ADB lower the security of the panel. Keep the panels in a trusted network and never expose port 5555 outside it.

## Requirements

- Windows with PowerShell, `adb` in PATH (Android platform-tools), Python 3.10+ in PATH.
- **Linux/macOS are not supported by `install.ps1`** (it uses Windows paths and Windows PowerShell features, and was only run on Windows). The parts in `tools/*.py` and `panel/*.sh` do not depend on the OS, so the same steps can be done by hand there (use `install.ps1` as the step-by-step reference), but that route is untested. A portable installer (bash/Python) would be a welcome contribution.
- A debloated panel (see the section on root). For the light and proximity sensors, an app that uses them must be running on the panel (otherwise Android does not report their readings).
- The panel in the same network, ADB over the network: `adb connect <IP>:5555` must work.
- Home Assistant with the Thread integration (to get the dataset) and an MQTT broker (for the sensors).

## Usage

Run from the kit folder. `<IP>` is the address of your panel. (`install.ps1` is a PowerShell script; `-ExecutionPolicy Bypass` is needed because Windows blocks `.ps1` scripts by default.)

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -PanelIp <IP> -Stage Check
powershell -ExecutionPolicy Bypass -File .\install.ps1 -PanelIp <IP> -Stage Probe
powershell -ExecutionPolicy Bypass -File .\install.ps1 -PanelIp <IP> -Stage Flash
powershell -ExecutionPolicy Bypass -File .\install.ps1 -PanelIp <IP> -Stage Join
powershell -ExecutionPolicy Bypass -File .\install.ps1 -PanelIp <IP> -Stage Sensors
```

`-Stage All` does everything in order, but it is better to go stage by stage and look at the result of each.

| Stage | What it does | Permanent change? |
|---|---|---|
| `Check` | checks root, the radio port, the Sonoff stack, and whether the light sensor is visible | no |
| `Probe` | disables, until reboot, the app that uses the radio and the Zigbee daemon, enters the bootloader, checks for version 1.12 and uploads the pin probe. Expected result: `NSPROBE OK RX=PD0 TX=PD1`. Needs the word `PROBE` typed | no (the probe returns to the bootloader by itself) |
| `Flash` | flashes the OpenThread firmware and, on success, permanently disables the Sonoff daemon (backup: `run.sh.nspanel-orig`). Needs the word `FLASH` typed | **yes** |
| `Join` | sends the TLV dataset to the radio, starts Thread and waits for the router/child role | dataset stored in the radio's memory |
| `Sensors` | asks for the panel name and broker details, deploys the sensors and (after confirmation, the word `AUTOSTART`) the autostart | files in `/data/local/nspanel_light` and in `run.sh` |

**Never skip the probe.** If the result is not `NSPROBE OK RX=PD0 TX=PD1`, do not flash the firmware.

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
If you are going to flash the radio again, create the file `/data/local/nspanel_light/no_uart` on the panel so that the status daemon does not hold the radio port.

## What changes on the panel

- `/vendor/bin/siliconlabs_host/run.sh`: replaced with a version that does not start the Sonoff stack (backup: `run.sh.nspanel-orig`), and after `Sensors` it also starts the sensor daemon.
- The factory `/system/bin/rootsudaemon.sh` is not touched.

### Undo

- Sonoff stack: `panel/restore_sonoff_zstack.sh` (as root), then reboot. The radio will still run the Thread firmware, so Zigbee only comes back after restoring the factory radio firmware (it is not part of this kit).
- Sensors: delete `/data/local/nspanel_light` on the panel (the autostart starts the daemon only if that file exists).

## Contents

| Path | Purpose |
|---|---|
| `install.ps1` | the staged installer |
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

The probe, flashing and Thread-joining steps are based on a procedure tested by hand. `install.ps1`, which automates them,
**has not been tested end to end on a panel yet**. Treat the first run with care and watch the result of every stage.

## License and credit

MIT License, see `LICENSE`. Use it however you like, but keep the copyright notice and please credit the author (pnaklicki) when you reuse or redistribute it.

The license covers the author's own code and documentation. The compiled firmware is built from components with their own licenses (Silicon Labs Simplicity SDK, OpenThread, and Nabu Casa's silabs-firmware-builder and watchdog extension); they are not covered by the MIT license above, and if you redistribute the firmware you must comply with their terms.
