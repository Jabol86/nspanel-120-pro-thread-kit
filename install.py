#!/usr/bin/env python3
"""NSPanel Pro 120 (variant of the Gen1 kit) -> Thread router (OpenThread).   Details: README.md, README.original.md

This variant expects the radio to be used by a Termux Zigbee bridge (bridge-cube, ember adapter, runit service
"cube") instead of the stock Sonoff stack. The Sensors stage is not available in this variant.

Usage (Windows, Linux, macOS; needs adb and Python 3.11+):
  python install.py --panel-ip <panel IP> --stage Check
  ... --stage Probe      pin probe (cannot brick the radio, but REPLACES the factory Zigbee firmware)
  ... --stage Flash      flash the Thread firmware (only after a successful probe!)
  ... --stage Join       join the Thread network (needs the dataset TLV)
  ... --stage Status     show the Thread state of the radio (changes nothing)
  ... --stage Sensors    NOT available in this NSPanel Pro 120 variant
  ... --stage All        Check, Probe, Flash and Join in order, asking before each stage

No personal data (IPs, keys, passwords) is stored in this package. You enter everything yourself, at run time.

WARNING: experimental, written by the author with AI help, not fully tested. Read README.md first.
"""
import argparse
import getpass
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import venv
from pathlib import Path

KIT = Path(__file__).resolve().parent
VENV = KIT / ".venv"
PY = VENV / ("Scripts/python.exe" if os.name == "nt" else "bin/python")
STAGES = ["Check", "Probe", "Flash", "Join", "Status", "Sensors", "All"]
REMOTE_TMP = "/data/local/tmp"
TOOLS_APP = "com.seaky.nspanelpro.tools"
SENSOR_DIR = "/data/local/nspanel_light"
CUBE_SV = "/data/data/com.termux/files/usr/var/service/cube"

ADB = ""          # "<ip>:5555", set in main()
PANEL_IP = ""
_bridges = []     # background `adb shell sh bridge.sh` processes started by this script

if os.name == "nt":
    os.system("")  # enables ANSI colours in the Windows console


# ------------------------------------------------------------------ output helpers
def say(text="", color=None):
    codes = {"red": "31", "green": "32", "yellow": "33", "cyan": "36"}
    if color and sys.stdout.isatty():
        print(f"\033[{codes[color]}m{text}\033[0m", flush=True)
    else:
        print(text, flush=True)


def step(text):
    say()
    say(f"=== {text} ===", "cyan")


def die(text):
    say()
    say(f"STOP: {text}", "red")
    stop_bridges()
    sys.exit(1)


def confirm_typed(word, what):
    say()
    say(what, "yellow")
    answer = input(f"To continue type {word} (anything else aborts): ").strip()
    if answer != word:
        die("aborted at your request, nothing further was changed")


def slug(text):
    return re.sub(r"[^a-z0-9_]", "", text.lower())


# ------------------------------------------------------------------ adb helpers
def _run(cmd, **kw):
    kw.setdefault("capture_output", True)
    kw.setdefault("text", True)
    kw.setdefault("errors", "replace")
    kw.setdefault("encoding", "utf-8")
    kw.setdefault("stdin", subprocess.DEVNULL)
    return subprocess.run(cmd, **kw)


def _clean(text):
    return (text or "").replace("\r", "").strip()


def adb_sh(cmd):
    r = _run(["adb", "-s", ADB, "shell", cmd])
    return _clean(r.stdout + r.stderr)


def adb_su(cmd):
    r = _run(["adb", "-s", ADB, "shell", f"su -c '{cmd}'"])
    return _clean(r.stdout + r.stderr)


def adb_push(local, remote):
    """Push a file; text scripts are converted to LF so they run on the panel even if checked out with CRLF."""
    local = Path(local)
    data = local.read_bytes()
    if local.suffix in (".sh", ".awk", ".template") or local.name.startswith("light.conf") or local.name.endswith(".tmp"):
        data = data.replace(b"\r\n", b"\n")
    with tempfile.TemporaryDirectory() as d:
        tmp = Path(d) / local.name
        tmp.write_bytes(data)
        r = _run(["adb", "-s", ADB, "push", str(tmp), remote])
    if r.returncode != 0:
        die(f"adb push of {local.name} failed: {_clean(r.stdout + r.stderr)}")


def ensure_tools():
    if sys.version_info < (3, 11):
        die("Python 3.11+ is required (the bootloader tools bellows / universal-silabs-flasher need it)")
    if not shutil.which("adb"):
        die("adb not found in PATH (Android platform-tools)")
    if not PY.exists():
        step("Creating a Python environment (.venv) and installing the bootloader tools")
        try:
            venv.EnvBuilder(with_pip=True).create(str(VENV))
        except Exception as e:
            shutil.rmtree(VENV, ignore_errors=True)
            die(f"could not create the Python environment ({e}). On Debian/Ubuntu install python3-venv first.")
        r = _run([str(PY), "-m", "pip", "install", "--quiet", "bellows==1.3.0", "universal-silabs-flasher==1.3.0"])
        if r.returncode != 0:
            shutil.rmtree(VENV, ignore_errors=True)
            die("pip failed to install bellows / universal-silabs-flasher:\n" + _clean(r.stdout + r.stderr))


def connect_panel():
    if not shutil.which("adb"):
        die("adb not found in PATH (Android platform-tools)")
    # Start the adb server without pipes: on Windows a server started from a captured adb call inherits the
    # pipes and the installer then waits for ever.
    subprocess.run(["adb", "start-server"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL)
    for _ in range(5):
        _run(["adb", "connect", ADB])
        time.sleep(2)
        r = _run(["adb", "-s", ADB, "get-state"])
        if r.returncode == 0 and r.stdout.strip() == "device":
            return
    die(f"cannot connect to {ADB} (ADB over the network: port 5555 must be open)")


# ------------------------------------------------------------------ bridge to the radio
def stop_bridges():
    for p in _bridges:
        try:
            p.terminate()
        except Exception:
            pass
    _bridges.clear()


def start_bridge():
    """One TCP connection = one run of the bridge on the panel, so the bridge is restarted before every command."""
    adb_su(f"sh {REMOTE_TMP}/kill_bridge.sh")
    stop_bridges()
    time.sleep(2)
    _bridges.append(subprocess.Popen(
        ["adb", "-s", ADB, "shell", f"sh {REMOTE_TMP}/bridge.sh"],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
    time.sleep(4)


def run_py(script, *args, extra_env=None, quiet=False):
    start_bridge()
    env = dict(os.environ, NSPANEL_IP=PANEL_IP, PYTHONIOENCODING="utf-8")
    if extra_env:
        env.update(extra_env)
    try:
        r = subprocess.run([str(PY), str(KIT / "tools" / script), *args], env=env, stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8",
                           errors="replace", timeout=600)
        out = r.stdout or ""
    except subprocess.TimeoutExpired as e:
        out = (e.stdout.decode("utf-8", "replace") if isinstance(e.stdout, bytes) else (e.stdout or "")) + "\n(timed out)"
    if not quiet:
        print(out, flush=True)
    return out


def prepare_bridge():
    adb_push(KIT / "tools" / "bridge_long.sh", f"{REMOTE_TMP}/bridge.sh")
    adb_push(KIT / "panel" / "kill_bridge.sh", f"{REMOTE_TMP}/kill_bridge.sh")
    adb_push(KIT / "panel" / "stop_sonoff_now.sh", f"{REMOTE_TMP}/stop_sonoff_now.sh")
    # Free the radio port (until reboot): disable the stock tools app if it is still present, and stop the
    # Sonoff Zigbee daemon. If the app is already removed (debloated panel), the command just reports an error.
    adb_sh(f"pm disable-user --user 0 {TOOLS_APP}")
    adb_su(f"sh {REMOTE_TMP}/stop_sonoff_now.sh")
    adb_push(KIT / "panel" / "stop_cube_now.sh", f"{REMOTE_TMP}/stop_cube_now.sh")
    out = adb_su(f"sh {REMOTE_TMP}/stop_cube_now.sh")
    say(out)
    held = out.split("--- ttyS5 holders (should be empty):")[-1].replace("--- end", "").strip()
    if held:
        adb_su(f"rm -f {REMOTE_TMP}/stop_cube_now.sh")
        die("something still holds /dev/ttyS5 (see above) - nothing was sent to the radio. Stop it and try again.")
    # If the sensor/status daemon is installed, keep it away from the radio port while we talk to the radio.
    # The file is removed again only after the Thread firmware is confirmed running (see release_uart).
    if adb_su(f"[ -d {SENSOR_DIR} ] && touch {SENSOR_DIR}/no_uart && echo held").endswith("held"):
        time.sleep(8)  # let a status cycle that may be running finish


def release_uart():
    adb_su(f"rm -f {SENSOR_DIR}/no_uart")


def enter_bootloader():
    """Put the radio into the Gecko bootloader and return the bootloader menu text."""
    out = run_py("probe_host.py", "enter", quiet=True)   # factory Zigbee firmware (EZSP); an error here is OK
    if "Traceback" in out:
        say("(no EZSP answer: expected when the radio does not run the Zigbee firmware)")
    else:
        print(out, flush=True)
    menu = run_py("xm.py", "menu")
    if re.search(r"Gecko Bootloader v1\.12", menu):
        return menu
    say("No bootloader menu yet. Trying the OpenThread CLI command 'reset bootloader' "
        "(works when the radio already runs the Thread firmware)...")
    run_py("cli.py", "reset bootloader")
    time.sleep(3)
    return run_py("xm.py", "menu")


def cleanup_panel(release=False):
    """Remove the helper files from the panel. release=True also lets the status daemon use the radio port again;
    do that only when the Thread firmware is known to be running (never while the radio sits in the bootloader)."""
    adb_su(f"sh {REMOTE_TMP}/kill_bridge.sh")
    stop_bridges()
    # separate call: kill_bridge.sh kills every shell whose command line mentions "bridge.sh", including a shell running both
    adb_su(f"rm -f {REMOTE_TMP}/bridge.sh {REMOTE_TMP}/kill_bridge.sh {REMOTE_TMP}/stop_sonoff_now.sh {REMOTE_TMP}/stop_cube_now.sh")
    if release:
        release_uart()


def recover_hint():
    return ("Nothing was uploaded, so the factory firmware is still on the radio. To get Zigbee back, power the panel "
            "off and on (a software reboot does not reset the radio, it has no reset line)"
            ". The Termux Zigbee bridge (cube) starts again on its own after that power cycle.")


# ------------------------------------------------------------------ stages
def stage_check():
    step("Panel check (changes nothing)")
    connect_panel()
    say("Model/platform  : %s / %s / Android %s" % (
        adb_sh("getprop ro.product.model"), adb_sh("getprop ro.board.platform"), adb_sh("getprop ro.build.version.release")))
    if adb_su("id -u") != "0":
        die("no root (su). This tool needs a panel with working su (userdebug).")
    say("Root            : OK")
    if not re.search(r"/dev/ttyS5$", adb_sh("ls /dev/ttyS5 2>&1"), re.M):
        die("/dev/ttyS5 not found - this does not look like an NSPanel Pro Gen1")
    say("Radio port      : /dev/ttyS5 OK")
    for applet in ("stty", "nc"):
        if "applet not found" in adb_sh(f"busybox {applet} --help 2>&1 | head -3"):
            die(f"busybox has no '{applet}' applet - the radio bridge cannot work on this panel")
    say("busybox         : stty / nc present")
    if adb_su(f"[ -d {CUBE_SV} ] && echo yes").endswith("yes"):
        say("Zigbee bridge   : Termux service 'cube' found (it will be stopped in Probe, disabled in Flash)")
    else:
        say("Zigbee bridge   : Termux service 'cube' NOT found", "yellow")
    holders = adb_su("for p in /proc/[0-9]*; do ls -l $p/fd 2>/dev/null | grep -q ttyS5 && "
                     "echo \"${p#/proc/} $(cat $p/cmdline | tr \"\\0\" \" \")\"; done")
    say("ttyS5 used by   : " + (holders or "(nobody)"))
    m = re.search(r"\d+", adb_sh("dumpsys sensorservice | grep -c 'Light sensor: last'"))
    visible = bool(m) and int(m.group()) >= 1
    say("Light sensor in Android: " + ("visible" if visible else
        "NOT VISIBLE (an app on the panel must use it, otherwise the Sensors stage will not work)"))
    say()
    say("Check finished. Next step: --stage Probe")


def stage_probe():
    step("Radio pin probe")
    ensure_tools()
    connect_panel()
    confirm_typed("PROBE",
        "The probe stops the panel's Zigbee (Termux bridge-cube, until reboot) and puts the radio into bootloader mode.\n"
        "If the bootloader is compatible, the probe firmware is uploaded: this REPLACES the factory Zigbee firmware of\n"
        "the radio, which is NOT included in this kit. After that, Zigbee on this panel is gone; the next step is Flash.\n"
        "The probe itself cannot brick the radio: it always returns to the bootloader.")
    prepare_bridge()
    say("Entering the radio bootloader...")
    menu = enter_bootloader()
    if not re.search(r"Gecko Bootloader v1\.12", menu):
        cleanup_panel()
        die("the bootloader is not Gecko Bootloader v1.12.x - DO NOT FLASH the firmware. Bootloader reply shown above.\n" + recover_hint())
    say("Bootloader: Gecko Bootloader v1.12 - compatible.")
    say("Uploading the pin probe...")
    up = run_py("xm.py", "upload", str(KIT / "firmware" / "nspanel_probe_flash.gbl"))
    if "AFTER EOT" not in up:
        cleanup_panel()
        die("probe upload failed (see above)")
    say("Running the probe and listening (up to ~90 s)...")
    res = run_py("probe_host.py", "runlisten")
    if "NSPROBE OK RX=PD0 TX=PD1" in res:
        say()
        say("PROBE RESULT: pins match (RX=PD0, TX=PD1). You can flash the Thread firmware.", "green")
        run_py("xm.py", "menu")
    else:
        run_py("xm.py", "menu")
        cleanup_panel()
        die("THE PROBE DID NOT CONFIRM pins RX=PD0/TX=PD1. DO NOT FLASH the Thread firmware: with wrong pins the radio "
            "goes silent and cannot be recovered. Report the result (RESULT section above) and the panel model.\n"
            "The radio now sits in its bootloader with the probe firmware; the factory Zigbee firmware is not on it any more.")
    cleanup_panel()
    say("The radio is left in the bootloader. Run --stage Flash next (until then the Thread firmware is not running).", "yellow")


def stage_flash():
    step("Flashing the Thread firmware")
    ensure_tools()
    connect_panel()
    confirm_typed("FLASH",
        "This flashes the OpenThread firmware to the MG21 radio. Do it only after a successful probe.\n"
        "A power loss during flashing may require flashing again.")
    prepare_bridge()
    menu = run_py("xm.py", "menu")
    if not re.search(r"Gecko Bootloader v1\.12", menu):
        say("The radio is not in the bootloader - trying to enter it...")
        menu = enter_bootloader()
        if not re.search(r"Gecko Bootloader v1\.12", menu):
            cleanup_panel()
            die("could not enter bootloader v1.12, nothing was flashed")
    up = run_py("xm.py", "upload", str(KIT / "firmware" / "nspanel_ot_ftd_v2_flash.gbl"))
    if "AFTER EOT" not in up:
        cleanup_panel()
        die("flashing did not finish successfully. The radio stays in the bootloader - run --stage Flash again.")
    cli = run_py("cli.py", "--run", "version", "nspguard", "state")
    if not re.search(r"OPENTHREAD", cli, re.I):
        cleanup_panel()
        die("the radio does not answer as OpenThread after flashing. Run --stage Flash again.")
    say("Firmware is running (OpenThread CLI answers).", "green")
    say("Disabling the Termux Zigbee bridge at boot (undo: panel/restore_cube.sh)...")
    adb_push(KIT / "panel" / "disable_cube.sh", f"{REMOTE_TMP}/disable_cube.sh")
    say(adb_su(f"sh {REMOTE_TMP}/disable_cube.sh"))
    adb_su(f"rm -f {REMOTE_TMP}/disable_cube.sh")
    cleanup_panel(release=True)
    say("Next step: --stage Join")


def stage_join():
    step("Joining the Thread network")
    ensure_tools()
    connect_panel()
    say("You need the active Thread dataset (TLV) of your network.")
    say("In Home Assistant: Settings -> Devices & services -> Thread -> your network -> show credentials (or copy the TLV).")
    say("The TLV contains the network key. It is not stored anywhere, only sent to the radio.")
    tlv = getpass.getpass("Paste the dataset TLV (hex, input is hidden): ").strip()
    if not re.fullmatch(r"[0-9a-fA-F]{100,}", tlv) or len(tlv) % 2:
        die("this does not look like a valid dataset TLV (hex, at least 100 characters, even length)")
    prepare_bridge()
    # "$NSP_TLV" is replaced by tools/cli.py with the environment variable, so the TLV never appears in a process list.
    run_py("cli.py", "--run", "dataset set active $NSP_TLV", "ifconfig up", "thread start", "state@5",
           extra_env={"NSP_TLV": tlv})
    tlv = None
    say("Waiting for the panel to join (up to about 3 min)...")
    ok = False
    for _ in range(12):
        time.sleep(15)
        st = run_py("cli.py", "state")
        if re.search(r"^\s*(router|leader|child)\s*$", st, re.M):
            ok = True
            break
    if ok:
        say("The panel is in the Thread network.", "green")
    else:
        say("No router/child role yet. Check in HA (Thread integration) after a few minutes, or run --stage Join again.", "yellow")
    run_py("cli.py", "nspguard", "neighbor table")
    cleanup_panel(release=True)


def stage_status():
    step("Thread status (changes nothing)")
    ensure_tools()
    connect_panel()
    prepare_bridge()
    run_py("cli.py", "state", "nspguard", "txpower", "channel", "rloc16", "neighbor table", "router table",
           "counters mac")
    cleanup_panel(release=True)


def stage_sensors():
    step("MQTT sensors (light, proximity, status)")
    die("the Sensors stage is not available in the NSPanel Pro 120 variant (it relies on the Sonoff run.sh)")
    connect_panel()
    if not re.match(r"[1-9]", adb_su('grep -c "disabled for OpenThread" /vendor/bin/siliconlabs_host/run.sh')):
        die("the Sonoff daemon must be disabled first (this happens in --stage Flash)")
    name = slug(input("Panel name without spaces, e.g. livingroom (letters/digits/_): "))
    if not name:
        die("empty name")
    label = input("Display name in HA, e.g. Office: ").strip()
    if not label or re.search(r'["\\$`\r\n]', label):
        die('the display name is empty or contains one of: " \\ $ `')
    mhost = input("MQTT broker address (IP or name): ").strip()
    mport = input("MQTT port [1883]: ").strip() or "1883"
    muser = input("MQTT user: ").strip()
    mpass = getpass.getpass("MQTT password (input is hidden): ")
    for v in (mhost, mport, muser, mpass):
        if not v or re.search(r"[\r\n]", v):
            die("invalid value (empty or contains a newline)")
    if not mport.isdigit():
        die("the port must be a number")

    with tempfile.TemporaryDirectory() as d:
        d = Path(d)
        template = (KIT / "panel" / "light.conf.template").read_text(encoding="utf-8")
        conf = template.replace("@NAME@", name).replace("@LABEL@", '"' + label + '"')
        (d / f"light.conf.{name}").write_bytes(conf.replace("\r\n", "\n").encode("utf-8"))
        (d / "mqcred.tmp").write_bytes(f"-h {mhost}\n-p {mport}\n-u {muser}\n-P {mpass}\n".encode("utf-8"))
        for f in ("light_mqtt.sh", "status_mqtt.sh", "filter.awk", "uart_parse.awk", "deploy_panel.sh"):
            adb_push(KIT / "panel" / f, f"{REMOTE_TMP}/{f}")
        adb_push(d / f"light.conf.{name}", f"{REMOTE_TMP}/light.conf.{name}")
        adb_push(d / "mqcred.tmp", f"{REMOTE_TMP}/mqcred.tmp")
    mpass = None
    release_uart()   # the Thread firmware is running at this point (Sonoff stack is disabled)
    say(adb_su(f"sh {REMOTE_TMP}/deploy_panel.sh {name}"))
    adb_sh(f"rm -f {REMOTE_TMP}/mqcred.tmp {REMOTE_TMP}/deploy_panel.sh")

    confirm_typed("AUTOSTART",
        "This will add the sensor start-up to /vendor/bin/siliconlabs_host/run.sh (already disabled) so the sensors\n"
        "start after a panel reboot. It briefly remounts /vendor read-write.")
    adb_push(KIT / "panel" / "install_autostart.sh", f"{REMOTE_TMP}/install_autostart.sh")
    say(adb_su(f"sh {REMOTE_TMP}/install_autostart.sh"))
    adb_su(f"rm -f {REMOTE_TMP}/install_autostart.sh")
    say()
    say(f"Done. A device 'NSPanel {label}' should appear in HA (MQTT). If there are no entities after about a minute, "
        "check /data/local/nspanel_light/light.log on the panel.")


def main():
    global ADB, PANEL_IP
    ap = argparse.ArgumentParser(description="NSPanel Pro 120: Thread router installer (variant of the Gen1 kit)")
    ap.add_argument("--panel-ip", required=True, help="IP address (or name) of the panel")
    ap.add_argument("--stage", default="Check", type=lambda s: next((x for x in STAGES if x.lower() == s.lower()), s),
                    choices=STAGES, help="stage to run (default: Check)")
    args = ap.parse_args()
    PANEL_IP = args.panel_ip.strip()
    if not re.fullmatch(r"[A-Za-z0-9._-]+", PANEL_IP):
        die("invalid panel address")
    ADB = f"{PANEL_IP}:5555"
    stages = {"Check": stage_check, "Probe": stage_probe, "Flash": stage_flash, "Join": stage_join, "Status": stage_status, "Sensors": stage_sensors}
    try:
        if args.stage == "All":
            for s in ("Check", "Probe", "Flash", "Join"):
                stages[s]()
        else:
            stages[args.stage]()
    except KeyboardInterrupt:
        say()
        say("Interrupted. The panel may still have the radio bridge running; re-run a stage or reboot the panel.", "yellow")
        stop_bridges()
        sys.exit(130)
    finally:
        stop_bridges()


if __name__ == "__main__":
    main()
