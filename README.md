# NSPanel Pro 120: Thread router (experimental)

🇵🇱 **Wersja polska: [README.pl.md](README.pl.md)**

⬇️ **Download: [nspanel-120-pro-thread-kit-v1.0.0.zip](https://github.com/Jabol86/nspanel-120-pro-thread-kit/raw/main/download/nspanel-120-pro-thread-kit-v1.0.0.zip)**

This is a variant of **[pnaklicki/nspanel-pro-thread-kit](https://github.com/pnaklicki/nspanel-pro-thread-kit)** (by pnaklicki, MIT license),
adapted for the **Sonoff NSPanel Pro 120**. It turns the panel's built-in radio (Silicon Labs EFR32MG21) from a Zigbee radio into a
**Thread router** (OpenThread FTD) that extends your existing Thread network.

All the credit for the firmware, the radio tools and the method goes to the original author. This variant only changes the
Android-side steps. Firmware build instructions and the Gen1 details are in the [original repository](https://github.com/pnaklicki/nspanel-pro-thread-kit).

> **This is a Thread router, not a Thread border router and not a Matter device.** The panel joins your existing Thread network
> (it needs a border router, for example the OpenThread Border Router add-on in Home Assistant) and relays traffic for other Thread devices.
> It does not connect Thread to your Wi-Fi/LAN.

## ⚠️ Warning

> **Disclaimer: you use this at your own risk.** The author of this repository is not responsible for any damage,
> including a bricked radio or panel, lost data, a lost warranty, a broken network or any other harm to your devices.
> Everything here is provided "as is", without any warranty.

- **Experimental. Tested on one NSPanel Pro 120 only.** Written with AI help (Claude, Anthropic). No warranty, use at your own risk.
- **Zigbee on the panel stops working for good.** The Zigbee firmware of the radio is overwritten in the `Probe` stage and is not included.
- You can brick the radio if something goes wrong. Read the code before running it.
- Root and unauthenticated network ADB make the panel less secure. Keep it in a trusted network.

## What this variant expects

The original kit expects the stock Sonoff Zigbee stack (`/vendor/bin/siliconlabs_host/run.sh`). The tested NSPanel Pro 120 did not have it.
Its radio was used by a **Zigbee bridge running in Termux** instead:

- `bridge-cube` (zigbee-herdsman, `ember` adapter, EmberZNet 8.0.2 / EZSP v14 on the radio) on `/dev/ttyS5`,
- started by the Termux runit service `cube` (`/data/data/com.termux/files/usr/var/service/cube`) through `pm2-runtime`.

If your panel still has the stock Sonoff stack, use the original kit (and know that the 120 was not tested there).

Other requirements are the same as in the original: a rooted, debloated panel with ADB over the network (`adb connect <IP>:5555`),
`adb` and **Python 3.11+** on your computer, and Home Assistant with a Thread network.

## Hardware found on the tested NSPanel Pro 120

| | |
|---|---|
| Platform | Rockchip PX30 (`rk3326`, model `px30_evb`), Android 8.1.0, firmware 4.10.0 |
| Radio port | `/dev/ttyS5`, 115200 baud |
| Radio bootloader | Gecko Bootloader v1.12.00 (same as Gen1) |
| Radio UART pins | RX = PD0, TX = PD1, confirmed by the pin probe (same as Gen1) |
| Antenna path | `SL_RAIL_ANTENNA_1` (the original firmware) works: about -81 dBm to the nearest router |

## Changes compared with the original

| File | Change |
|---|---|
| `install.py` | `Check` looks for busybox (`stty`, `nc`), the Termux service `cube` and shows who holds `/dev/ttyS5`, instead of requiring the Sonoff `run.sh`. Before talking to the radio it stops `cube` (until reboot) and stops if the port is still busy. `Flash` disables `cube` at boot instead of editing the Sonoff `run.sh`. New `Status` stage (read-only). `Sensors` is disabled. `adb start-server` is run first (fixes a hang on Windows). |
| `panel/stop_cube_now.sh` | new: stops the `cube` service and leftover `pm2-runtime` / `bridge-cube` processes, lists the holders of `/dev/ttyS5` |
| `panel/disable_cube.sh` | new: disables `cube` at boot (creates the runit `down` file) |
| `panel/restore_cube.sh` | new: undo of `disable_cube.sh` |
| `tools/bridge_long.sh` | adds `-crtscts`: `bridge-cube` leaves hardware flow control on, the Thread firmware does not use it |

Not changed: both firmware files (same SHA256, see `firmware/SHA256SUMS.txt`), the bootloader / XMODEM / probe / CLI tools,
the safety checks (Gecko Bootloader v1.12 and `NSPROBE OK RX=PD0 TX=PD1` are required) and the `Join` stage.

## Usage

Download the ready package **[nspanel-120-pro-thread-kit-v1.0.0.zip](https://github.com/Jabol86/nspanel-120-pro-thread-kit/raw/main/download/nspanel-120-pro-thread-kit-v1.0.0.zip)** (also in the `download/` folder) and unpack it.
Open a terminal in the unpacked folder (Windows: PowerShell). Connect to the panel first:

```
adb start-server
adb connect <IP>:5555
```

Then run the stages one by one and read the output of each one before you continue:

```
python install.py --panel-ip <IP> --stage Check
python install.py --panel-ip <IP> --stage Probe
python install.py --panel-ip <IP> --stage Flash
python install.py --panel-ip <IP> --stage Join
python install.py --panel-ip <IP> --stage Status
```

| Stage | What it does | Permanent? |
|---|---|---|
| `Check` | root, `/dev/ttyS5`, busybox, the `cube` service, who uses the radio, light sensor | No |
| `Probe` | stops `cube`, puts the radio into the bootloader (EZSP), checks Gecko Bootloader v1.12, uploads the pin probe. Expected: `NSPROBE OK RX=PD0 TX=PD1`. Type `PROBE` to confirm. | **Yes: Zigbee firmware is overwritten** |
| `Flash` | uploads the OpenThread firmware, checks the CLI, disables `cube` at boot. Type `FLASH` to confirm. | **Yes** |
| `Join` | asks for the Thread dataset (hidden input), starts Thread, waits for router/child | dataset stored in the radio |
| `Status` | shows `state`, `txpower`, `channel`, neighbor and router tables | No |

**Never flash if the probe does not print `NSPROBE OK RX=PD0 TX=PD1`.** If the bootloader is not v1.12, nothing is uploaded:
power-cycle the panel and the Zigbee bridge comes back.

The Thread dataset: Home Assistant → Settings → Devices & services → Thread → Configure → your network → network info → active dataset TLV.
It contains your network key: paste it only into the installer, never into chats, issues or logs.

### Checking the result

- `Status` should show `state: router` (it may be `child` for the first minutes).
- Home Assistant does not list plain Thread routers. In the CLI of a border router (for example `ot-ctl router table` in the OTBR add-on,
  or the OpenThread console of an SMLIGHT SLZB device) the panel appears in `router table` with its extended MAC.
- The Home Assistant network map is built from Matter devices, so the panel is not drawn there.
- A software reboot (`adb reboot`) does not reset the radio (no reset line). To test a cold start, cut the power for about 10 s.

### Troubleshooting (Windows)

- **The installer hangs at the first line or says `cannot connect`:** a stuck adb server. In PowerShell:
  `netstat -ano | findstr :5037` shows its PID, stop it with `Stop-Process -Id <PID> -Force` (run PowerShell as administrator if access is denied),
  then `adb start-server` and `adb connect <IP>:5555` again.
- **`python` opens the Microsoft Store:** install Python 3.12 (`winget install -e --id Python.Python.3.12`) with "Add python.exe to PATH" and reopen PowerShell.

## Undo

- The Zigbee bridge autostart: run `panel/restore_cube.sh` on the panel as root. This is only useful with a Zigbee (EZSP) firmware on the radio,
  which is not part of this kit.

## License and credit

MIT License, see `LICENSE`. Original work © 2026 pnaklicki: https://github.com/pnaklicki/nspanel-pro-thread-kit.
The compiled firmware is built from components with their own licenses (Silicon Labs Simplicity SDK, OpenThread, Nabu Casa's
silabs-firmware-builder and watchdog extension). Those are not covered by the MIT license; if you redistribute the firmware, follow their terms.
The firmware sources and build manifests are in `source/`.
Not affiliated with Sonoff/ITEAD, Silicon Labs, Nabu Casa or SMLIGHT.
