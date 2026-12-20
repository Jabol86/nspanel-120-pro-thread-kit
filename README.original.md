# NSPanel Pro Gen1: Thread router + MQTT sensors

This kit turns the built-in radio of a Sonoff NSPanel Pro **Gen1** (Silicon Labs EFR32MG21, part EFR32MG21A020F768IM32) from a Zigbee radio into a **Thread router** (OpenThread FTD).
It can also add MQTT sensors for Home Assistant to the panel: light level, proximity and diagnostics.

> **This is Thread, not Matter.** The panel does not become a Matter device. It becomes a Thread router that extends your Thread network,
> which other Thread devices (including Matter-over-Thread devices) can use.

## ⚠️ Warning: this code is not safe and not fully tested

- **The code was written by the author with AI help** (Claude, Anthropic). The author built and tested it on their own panels; the AI helped write the scripts and the documentation. It has had no independent review or audit.
- **The installer is only lightly tested.** See [What was tested](#what-was-tested) for exactly what was and was not tested.
- **There is no warranty.** Everything is provided "as is", at your own risk. The author is not responsible for damaged hardware, lost data, a lost warranty or a broken network.
- **You can brick the radio.** Flashing radio firmware, changing `/vendor` and installing an autostart are changes to the system. With a mistake the radio can become unreachable, and without access to its reset/SWD lines it may be impossible to recover.
- **The code does risky things by design:** it disables the Sonoff Zigbee stack, uses `su`, works over ADB without authentication (port 5555), and stores the MQTT broker credentials in a file on the panel.
- **Do not run anything you have not read.** Read `install.py`, `panel/*.sh` and `tools/*.py`, and check the firmware checksums (see [Verify the firmware files](#verify-the-firmware-files)) before you flash anything.
- Do not use this on a panel you depend on (alarm, heating) until you have tried it on a panel you can afford to lose.
- This project is not affiliated with Sonoff/ITEAD, Silicon Labs or Nabu Casa. Product names belong to their owners.

## Before you start

- **Zigbee on the panel stops working, for good.** The radio can run either Zigbee or Thread. The factory Zigbee firmware is overwritten during the `Probe` stage and is not included in this kit. Do not use this if you need the panel as a Zigbee coordinator or router.
- **Only one hardware batch was tested:** four Gen1 panels. Another hardware revision may use different pins or a different bootloader. That is why the `Probe` stage checks both and refuses to continue if they do not match.
- **Every stage that changes something asks you to type a confirmation word** (`PROBE`, `FLASH`, `AUTOSTART`).

## Root and a debloated panel (required)

The kit **requires root on the panel** and does not provide it. Without root it cannot reach the radio port (`/dev/ttyS5`), flash the radio, disable the Sonoff stack or install the autostart.

- The author got root and ADB over the network with **nspanel_pro_roottool_apk**: https://github.com/seaky/nspanel_pro_roottool_apk . This kit does not contain that tool, does not install it and is not affiliated with it. If you take the same route, read its documentation and code first; it is a separate project with its own risks.
- **The panel must be debloated:** the factory Sonoff launcher removed and your own launcher installed instead, following the instructions in the repository above. This kit assumes that state and does not do it for you. It was not tested on a panel that still runs the factory software.
- **The Sonoff apps and the NSPanel Pro Tools app should be removed** as part of the debloat. To be safe, the installer still tries to disable the NSPanel Pro Tools app (`pm disable-user com.seaky.nspanelpro.tools`) and stops the Sonoff Zigbee daemon before it talks to the radio. If they are already gone, these steps do nothing. (On the author's panels the app was disabled, not removed, so the "already removed" case was not tested.)
- Check root by hand before you start:

  ```
  adb connect <IP>:5555
  adb -s <IP>:5555 shell su -c id
  ```

  `uid=0(root)` means you can continue. An error, or no `su`, means this kit will not work on that panel. The `Check` stage runs the same test.
- Root and unauthenticated ADB make the panel less secure. Keep the panels in a trusted network and never expose port 5555 to the internet.

## Requirements

- **A computer** with Windows, Linux or macOS, with:
  - `adb` (Android platform-tools) in PATH,
  - **Python 3.11 or newer** in PATH (on Debian/Ubuntu also the `python3-venv` package),
  - internet access the first time: the installer creates a local Python environment (`.venv`) and installs `bellows` and `universal-silabs-flasher` there.
- On Windows, run the installer from PowerShell, Command Prompt or Windows Terminal. Do not use Git Bash/mintty, where hidden password input does not work.
- **The panel** on the same network, rooted and debloated (see above), with ADB over the network: `adb connect <IP>:5555` must work.
- For the light and proximity sensors, an app on the panel must be using those sensors (for example a launcher or kiosk app that adjusts the screen brightness). Android only reports fresh readings while some app is using a sensor. The `Check` stage tells you whether the light sensor is visible.
- **Home Assistant** with the Thread integration (for the network dataset) and an MQTT broker (for the sensors).

## Usage

1. Download the repository (green **Code** button → **Download ZIP**, or `git clone`) and open a terminal in its folder.
2. Run the stages one by one. `<IP>` is the IP address of your panel. Use `python` on Windows and `python3` on Linux/macOS.

```
python install.py --panel-ip <IP> --stage Check
python install.py --panel-ip <IP> --stage Probe
python install.py --panel-ip <IP> --stage Flash
python install.py --panel-ip <IP> --stage Join
python install.py --panel-ip <IP> --stage Sensors
```

`--stage All` runs everything in one go, but going stage by stage lets you read the result of each one before you continue.

| Stage | What it does | Permanent change? |
|---|---|---|
| `Check` | Checks root, the radio port, the Sonoff stack, and whether the light sensor is visible. | No. |
| `Probe` | Stops the Zigbee software on the panel (until reboot), puts the radio into its bootloader, checks that it is Gecko Bootloader 1.12, then uploads and runs a small pin-probe firmware. Expected result: `NSPROBE OK RX=PD0 TX=PD1`. Asks for `PROBE`. | **Yes: uploading the probe overwrites the factory Zigbee firmware.** The probe always returns to the bootloader, so it cannot brick the radio. |
| `Flash` | Uploads the OpenThread firmware, checks that it answers, then permanently disables the Sonoff Zigbee daemon (backup: `run.sh.nspanel-orig`). Asks for `FLASH`. | **Yes.** |
| `Join` | Asks for your Thread dataset (hidden input), sends it to the radio, starts Thread and waits until the panel is a router or child. | The dataset is stored in the radio. |
| `Sensors` | Optional. Asks for a panel name and the MQTT broker details, installs the sensor scripts on the panel and, after you type `AUTOSTART`, makes them start at boot. | Files in `/data/local/nspanel_light` and a change to `run.sh`. |

**Never skip the probe.** If the result is not `NSPROBE OK RX=PD0 TX=PD1`, do not flash the firmware.

**The point of no return for Zigbee is the probe upload**, not the `Flash` stage. If the bootloader check fails, nothing has been uploaded yet.

### Thread dataset (Join stage)

Get the active operational dataset of your Thread network from Home Assistant (Settings → Devices & services → Thread → Configure; open your preferred network and copy its dataset). It is a long hex string (TLV).
The dataset contains your network key. The installer reads it as hidden input, passes it to the radio through an environment variable and does not store it anywhere.
Do not paste it into chats, issues or logs.

### MQTT sensors (Sensors stage)

The installer asks for a short panel name (letters, digits, `_`), a display name and the MQTT broker details. It creates a device "NSPanel <display name>" in Home Assistant through MQTT discovery, with:

- **Light sensor** (`sensor.nspanel_<name>_illuminance`, lx): median of 3 samples. It is published only on a real change (at least 6 lx and at least 4 %), at most once every 2 s, plus a heartbeat every 5 min.
- **Proximity** (`sensor.nspanel_<name>_proximity`): the raw sensor value, for `numeric_state` automations, with a change threshold and a rate limit.
- **Diagnostics**: Thread role, neighbors, children, best signal, IP send failures, Wi-Fi signal / access point / frequency, last restart, load and swap. These are published only when they change noticeably, so the Home Assistant database is not flooded.

The broker credentials are stored only on the panel, in `/data/local/nspanel_light/cfg/mosquitto_pub` (mode 600). The installer does not keep them on your computer.

While `Probe`, `Flash` and `Join` talk to the radio, the installer creates `/data/local/nspanel_light/no_uart`, so that the diagnostics script leaves the radio port alone. It removes the file once the Thread firmware is confirmed running. If you talk to the radio with your own tools, create that file yourself first.

### Re-flashing a converted panel

To flash the firmware again (for example a newer build), run `Probe` and `Flash` again. The installer gets into the bootloader with the OpenThread CLI command `reset bootloader`. The network dataset normally survives; if the panel does not rejoin, run `Join` again.

## Verify the firmware files

Windows (PowerShell):

```
Get-FileHash firmware\*.gbl -Algorithm SHA256
```

Linux/macOS:

```
cd firmware && sha256sum -c SHA256SUMS.txt
```

Compare the result with `firmware/SHA256SUMS.txt`.

## What changes on the panel

- `/vendor/bin/siliconlabs_host/run.sh` (the script that started the Sonoff Zigbee stack at boot) is replaced by a version that does not start it. The original is kept as `run.sh.nspanel-orig`. After the `Sensors` stage, `run.sh` also starts the sensor scripts.
- The NSPanel Pro Tools app, if still installed, is disabled.
- With the `Sensors` stage: the folder `/data/local/nspanel_light`.
- The factory boot script `/system/bin/rootsudaemon.sh` is not touched.

### Undo

- Sonoff stack: run `panel/restore_sonoff_zstack.sh` on the panel as root, then reboot. The radio still runs the Thread firmware, so Zigbee will not work again unless you flash a Zigbee (EZSP) firmware for this radio yourself. That is not part of this kit and was never tested.
- Sensors: delete `/data/local/nspanel_light` on the panel. The autostart only starts the sensors if `/data/local/nspanel_light/light_mqtt.sh` exists.

## Troubleshooting

- **`Check` says the light sensor is not visible:** no app on the panel is using the light sensor. Start an app that does (see Requirements). Without it, the `Sensors` stage has no data to publish.
- **`Probe` stops at the bootloader check:** nothing was uploaded and the factory firmware is still on the radio. Do not continue. To get Zigbee back, power the panel off and on (a software reboot does not reset the radio, which has no reset line).
- **`Probe` does not confirm the pins:** do not flash. The radio sits in its bootloader with the probe on it. Please report the output and the panel version.
- **`Flash` fails during the upload:** the radio stays in its bootloader. Run `--stage Flash` again.
- **`Join` does not reach router/child within 3 minutes:** wait a few minutes and look at the Thread integration in Home Assistant, or run `--stage Join` again.
- **No sensors appear in Home Assistant:** look at `/data/local/nspanel_light/light.log` and `status.log` on the panel (`adb shell su -c "tail /data/local/nspanel_light/light.log"`).
- **The installer was interrupted:** run the stage again. If the radio does not answer, reboot the panel and run `Probe` / `Flash` again.

## Contents

| Path | Purpose |
|---|---|
| `install.py` | the staged installer (Windows, Linux, macOS) |
| `firmware/` | Thread firmware (`nspanel_ot_ftd_v2_flash.gbl`), pin probe (`nspanel_probe_flash.gbl`), SHA256 sums |
| `tools/` | helpers used by the installer: radio port bridge, XMODEM uploader, pin-probe host, OpenThread CLI console, GBL tools |
| `panel/` | scripts that run on the panel: disable/restore the Sonoff stack, sensor scripts, autostart |
| `source/` | firmware sources and build manifests for Nabu Casa's silabs-firmware-builder (`nspanel_ot_ftd.yaml` is the one used; `nspanel_ot_ftd_ant0.yaml` is the same build with the other antenna path, kept for comparison; `nspanel_probe.yaml` builds the pin probe) |

## Hardware details

- Radio UART: RX = PD0, TX = PD1, 115200 baud, no hardware flow control. Android device: `/dev/ttyS5`.
- Bootloader: Gecko Bootloader v1.12.00; application from 0x4000; NVM3 0xB4000–0xBE000.
- Antenna `SL_RAIL_ANTENNA_1`, transmit power 9–10 dBm.
- The panel's main processor cannot reset the radio (no reset line).

### Crash-loop protection (in the firmware)

The firmware counts hardware failures only (watchdog, crash, flash error, fatal error, fault). Three such failures within 120 s of start-up send the radio to the bootloader, so it can always be re-flashed.
After 120 s of stable operation the counter is cleared. The CLI command `nspguard` shows the state.

## Build the firmware yourself

The ready-made firmware is in `firmware/` for convenience, but you do not have to trust it: you can build it from the sources in `source/`.
A self-built image will not be byte-for-byte identical to the one here (it contains the build date), so its checksum will differ.

1. Clone https://github.com/NabuCasa/silabs-firmware-builder.
2. Copy `source/src/*` into its `src/` folder and `source/manifests/nspanel` into its `manifests/` folder.
3. In the builder container (`ghcr.io/nabucasa/silabs-firmware-builder:latest`), from the builder folder, run:

   ```
   python3 -m tools.build_project --manifest manifests/nspanel/nspanel_ot_ftd.yaml --output gbl --output-dir /tmp/out --build-dir /tmp/build
   ```

4. Bootloader 1.12 does not understand the newer "erase and program" records, so convert the image and check it:

   ```
   python tools/gbl_to_prog.py <built.gbl> <converted.gbl>
   python tools/gblinfo.py <converted.gbl>
   ```

   (`tools/` here is this kit's folder.) `gblinfo.py` should show `PROG` records starting at `0x00004000` and `END ... OK`.

Build inside the container's own filesystem: on a folder mounted from Windows, the Simplicity build tool (`slc`) runs into a time limit.

## What was tested

- **Windows:** all stages (`Check`, `Probe`, `Flash`, `Join`, `Sensors`) on one panel, end to end, followed by a reboot (the autostart, the radio and the sensors came back on their own). That panel **had already been converted**, so the installer entered the bootloader with `reset bootloader`.
- **Not tested through the installer:** a panel whose radio still runs the factory Zigbee firmware (the installer then enters the bootloader through the Zigbee/EZSP protocol). The same steps were done by hand earlier on four panels.
- **Linux** (Debian, Python 3.11, in a container): `Check`, the dependency install and read-only access to the radio. **macOS:** not tested.
- All stages were also run against a simulated panel, including the failure cases (wrong pins, wrong bootloader, wrong confirmation word, invalid dataset), which must stop before anything is uploaded.

Treat the first run on a new panel with care and read the output of every stage.

## License and credit

MIT License, see `LICENSE`. Use it however you like, but keep the copyright notice, and please credit the author (pnaklicki) when you reuse or redistribute it.

The license covers the author's own code and documentation. The compiled firmware is built from components with their own licenses (Silicon Labs Simplicity SDK, OpenThread, and Nabu Casa's silabs-firmware-builder and watchdog extension). Those are not covered by the MIT license, and if you redistribute the firmware you must follow their terms.
