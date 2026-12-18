# NSPanel Pro Gen1 -> Thread router (OpenThread) + MQTT sensors.   Details: README.md
#
# Usage (PowerShell, on a computer with adb and Python 3.10+):
#   powershell -ExecutionPolicy Bypass -File .\install.ps1 -PanelIp <panel IP> -Stage Check
#   ... -Stage Probe      pin probe (safe, changes nothing permanently)
#   ... -Stage Flash      flash the Thread firmware (only after a successful probe!)
#   ... -Stage Join       join the Thread network (needs the dataset TLV)
#   ... -Stage Sensors    light / proximity / status sensors over MQTT
#   ... -Stage All        everything in order, asking before each stage
#
# No personal data (IPs, keys, passwords) is stored in this package. You enter everything yourself, at run time.
#
# WARNING: experimental, written by the author with AI help, not fully tested. Read README.md first.
param(
  [Parameter(Mandatory=$true)][string]$PanelIp,
  [ValidateSet("Check","Probe","Flash","Join","Sensors","All")][string]$Stage = "Check"
)
$ErrorActionPreference = "Stop"
$Kit  = $PSScriptRoot
$Adb  = "$PanelIp`:5555"
$env:NSPANEL_IP = $PanelIp
$Venv = Join-Path $Kit ".venv"
$Py   = Join-Path $Venv "Scripts\python.exe"

function Say($t, $ForegroundColor = $null) {
  if ($ForegroundColor) { Write-Host $t -ForegroundColor $ForegroundColor } else { Write-Host $t }
}
function Step($t) { Write-Host ""; Write-Host "=== $t ===" -ForegroundColor Cyan }
function Die($t)  { Write-Host ""; Write-Host "STOP: $t" -ForegroundColor Red; exit 1 }
function Confirm-Typed($word, $what) {
  Write-Host ""; Write-Host $what -ForegroundColor Yellow
  $a = Read-Host "To continue type $word (anything else aborts)"
  if ($a -ne $word) { Die "aborted at your request, nothing further was changed" }
}
# Native commands write to stderr in normal operation; do not let that abort the script (Windows PowerShell 5.1).
function Adb-Sh($cmd)   { $ErrorActionPreference = "Continue"; (& adb -s $Adb shell $cmd 2>&1 | Out-String).Trim() }
function Adb-Su($cmd)   { $ErrorActionPreference = "Continue"; (& adb -s $Adb shell "su -c '$cmd'" 2>&1 | Out-String).Trim() }
function Adb-Push($local, $remote) { $ErrorActionPreference = "Continue"; & adb -s $Adb push $local $remote 2>&1 | Out-Null }
function Slug($s) { return ($s.ToLower() -replace '[^a-z0-9_]','') }

function Ensure-Tools {
  if (-not (Get-Command adb -ErrorAction SilentlyContinue)) { Die "adb not found in PATH (Android platform-tools)" }
  if (-not (Get-Command python -ErrorAction SilentlyContinue)) { Die "Python 3.10+ not found in PATH" }
  if (-not (Test-Path $Py)) {
    Step "Creating a Python environment (.venv) and installing the bootloader tools"
    & python -m venv $Venv
    & $Py -m pip install --quiet bellows==1.3.0 universal-silabs-flasher==1.3.0
    if ($LASTEXITCODE -ne 0) { Die "pip failed to install bellows / universal-silabs-flasher" }
  }
}
function Connect-Panel {
  for ($i=0; $i -lt 5; $i++) {
    $ErrorActionPreference = "Continue"
    & adb connect $Adb 2>&1 | Out-Null; Start-Sleep 2
    if ((& adb -s $Adb get-state 2>$null) -match "device") { return }
  }
  Die "cannot connect to $Adb (ADB over the network: port 5555 must be open)"
}
function Write-LF($path, $text) {
  [IO.File]::WriteAllText($path, ($text -replace "`r`n","`n"), (New-Object Text.UTF8Encoding $false))
}

# One TCP connection = one run of the bridge on the panel, so the bridge is restarted before every command.
function Start-Bridge {
  Adb-Su "sh /data/local/tmp/kill_bridge.sh" | Out-Null
  Start-Sleep 2
  Start-Process adb -ArgumentList '-s',$Adb,'shell','sh /data/local/tmp/bridge.sh' -WindowStyle Hidden
  Start-Sleep 4
}
function Run-Py([string[]]$pyArgs) {
  Start-Bridge
  $ErrorActionPreference = "Continue"
  $out = & $Py (Join-Path $Kit ("tools\" + $pyArgs[0])) @($pyArgs[1..($pyArgs.Length-1)]) 2>&1 | Out-String
  Write-Host $out
  return $out
}
function Prepare-Bridge {
  Adb-Push (Join-Path $Kit "tools\bridge_long.sh") "/data/local/tmp/bridge.sh"
  Adb-Push (Join-Path $Kit "panel\kill_bridge.sh") "/data/local/tmp/kill_bridge.sh"
  Adb-Push (Join-Path $Kit "panel\stop_sonoff_now.sh") "/data/local/tmp/stop_sonoff_now.sh"
  # Free the radio port (until reboot): disable the stock tools app if it is still present, and stop the Sonoff Zigbee daemon.
  # If the app is already removed (debloated panel), the command just reports an error and we carry on.
  Adb-Sh "pm disable-user --user 0 com.seaky.nspanelpro.tools" | Out-Null
  Adb-Su "sh /data/local/tmp/stop_sonoff_now.sh" | Out-Null
}
function Cleanup-Panel {
  Adb-Su "sh /data/local/tmp/kill_bridge.sh; rm -f /data/local/tmp/bridge.sh /data/local/tmp/kill_bridge.sh /data/local/tmp/stop_sonoff_now.sh" | Out-Null
}
$RecoverHint = "If the radio still runs Zigbee and you want factory behaviour back: adb -s $Adb shell pm enable com.seaky.nspanelpro.tools (if that app is installed), then reboot the panel."

# ---------------------------------------------------------------- Check
function Stage-Check {
  Step "Panel check (changes nothing)"
  Connect-Panel
  Say ("Model/platform  : " + (Adb-Sh "getprop ro.product.model") + " / " + (Adb-Sh "getprop ro.board.platform") + " / Android " + (Adb-Sh "getprop ro.build.version.release"))
  $id = Adb-Su "id -u"
  if ($id -ne "0") { Die "no root (su). This tool needs a panel with working su (userdebug)." }
  Say "Root            : OK"
  if (-not ((Adb-Sh "ls /dev/ttyS5 2>&1") -match "/dev/ttyS5$")) { Die "/dev/ttyS5 not found - this does not look like an NSPanel Pro Gen1" }
  Say "Radio port      : /dev/ttyS5 OK"
  if (-not ((Adb-Su "ls /vendor/bin/siliconlabs_host/run.sh 2>&1") -match "run.sh$")) { Die "/vendor/bin/siliconlabs_host/run.sh not found - Sonoff stack not found, wrong hardware" }
  Say "Sonoff stack    : found"
  $sens = Adb-Sh "dumpsys sensorservice | grep -c 'Light sensor: last'"
  Say ("Light sensor in Android: " + $(if ($sens -ge 1) {"visible"} else {"NOT VISIBLE (an app on the panel must use it, otherwise the Sensors stage will not work)"}))
  Say ""
  Say "Check finished. Next step: -Stage Probe"
}

# ---------------------------------------------------------------- Probe
function Stage-Probe {
  Step "Radio pin probe (safe)"
  Ensure-Tools; Connect-Panel
  Confirm-Typed "PROBE" ("The probe will temporarily stop the panel's Zigbee (stock tools app + Sonoff daemon) and briefly put the radio into bootloader mode.`nIf the probe fails, Zigbee comes back after: adb pm enable ... and a reboot of the panel.")
  Prepare-Bridge
  Say "Entering the radio bootloader (EZSP -> launchStandaloneBootloader)..."
  Run-Py @("probe_host.py","enter") | Out-Null     # an error is OK when the radio is already in the bootloader
  $menu = Run-Py @("xm.py","menu")
  if ($menu -notmatch "Gecko Bootloader v1\.12") { Cleanup-Panel; Die "the bootloader is not Gecko Bootloader v1.12.x - DO NOT FLASH the firmware. Bootloader reply shown above.`n$RecoverHint" }
  Say "Bootloader: Gecko Bootloader v1.12 - compatible."
  Say "Uploading the pin probe..."
  $up = Run-Py @("xm.py","upload",(Join-Path $Kit "firmware\nspanel_probe_flash.gbl"))
  if ($up -notmatch "AFTER EOT") { Cleanup-Panel; Die "probe upload failed (see above)" }
  Say "Running the probe and listening (up to ~90 s)..."
  $res = Run-Py @("probe_host.py","runlisten")
  if ($res -match "NSPROBE OK RX=PD0 TX=PD1") {
    Say ""; Say "PROBE RESULT: pins match (RX=PD0, TX=PD1). You can flash the Thread firmware." -ForegroundColor Green
    Run-Py @("xm.py","menu") | Out-Null
  } else {
    Run-Py @("xm.py","menu") | Out-Null
    Cleanup-Panel
    Die "THE PROBE DID NOT CONFIRM pins RX=PD0/TX=PD1. DO NOT FLASH the Thread firmware: with wrong pins the radio goes silent and cannot be recovered. Report the result (RESULT section above) and the panel model.`n$RecoverHint"
  }
  Cleanup-Panel
}

# ---------------------------------------------------------------- Flash
function Stage-Flash {
  Step "Flashing the Thread firmware"
  Ensure-Tools; Connect-Panel
  Confirm-Typed "FLASH" "This flashes the OpenThread firmware to the MG21 radio. Do it only after a successful probe, on a Gen1 panel. A power loss during flashing may require flashing again."
  Prepare-Bridge
  $menu = Run-Py @("xm.py","menu")
  if ($menu -notmatch "Gecko Bootloader v1\.12") {
    Say "The radio is not in the bootloader - trying to enter it..."
    Run-Py @("probe_host.py","enter") | Out-Null
    $menu = Run-Py @("xm.py","menu")
    if ($menu -notmatch "Gecko Bootloader v1\.12") { Cleanup-Panel; Die "could not enter bootloader v1.12, nothing was flashed" }
  }
  $up = Run-Py @("xm.py","upload",(Join-Path $Kit "firmware\nspanel_ot_ftd_v2_flash.gbl"))
  if ($up -notmatch "AFTER EOT") { Cleanup-Panel; Die "flashing did not finish successfully. The radio stays in the bootloader - run -Stage Flash again." }
  $cli = Run-Py @("cli.py","--run","version","nspguard","state")
  if ($cli -notmatch "OpenThread") { Cleanup-Panel; Die "the radio does not answer as OpenThread after flashing. Run -Stage Flash again." }
  Say "Firmware is running (OpenThread CLI answers)." -ForegroundColor Green
  Say "Permanently disabling the Sonoff Zigbee daemon (backup: run.sh.nspanel-orig)..."
  Adb-Push (Join-Path $Kit "panel\disable_sonoff_zstack.sh") "/data/local/tmp/disable_sonoff_zstack.sh"
  Say (Adb-Su "sh /data/local/tmp/disable_sonoff_zstack.sh")
  Adb-Su "rm -f /data/local/tmp/disable_sonoff_zstack.sh" | Out-Null
  Cleanup-Panel
  Say "Next step: -Stage Join"
}

# ---------------------------------------------------------------- Join
function Stage-Join {
  Step "Joining the Thread network"
  Ensure-Tools; Connect-Panel
  Say "You need the active Thread dataset (TLV) of your network."
  Say "In Home Assistant: Settings -> Devices & services -> Thread -> your network -> show credentials (or copy the TLV)."
  Say "The TLV contains the network key. It is not stored anywhere, only sent to the radio."
  $sec = Read-Host "Paste the dataset TLV (hex)" -AsSecureString
  $tlv = [System.Net.NetworkCredential]::new("", $sec).Password.Trim()
  if ($tlv -notmatch '^[0-9a-fA-F]{100,}$' -or ($tlv.Length % 2) -ne 0) { Die "this does not look like a valid dataset TLV (hex, at least 100 characters, even length)" }
  Prepare-Bridge
  $env:NSP_TLV = $tlv
  try {
    Run-Py @("cli.py","--run","dataset set active `$NSP_TLV","ifconfig up","thread start","state@5") | Out-Null
  } finally { Remove-Item Env:\NSP_TLV -ErrorAction SilentlyContinue; $tlv = $null }
  Say "Waiting for the panel to join (up to about 3 min)..."
  $ok = $false
  for ($i=0; $i -lt 12 -and -not $ok; $i++) {
    Start-Sleep 15
    $st = Run-Py @("cli.py","state")
    if ($st -match "(?m)^\s*(router|leader|child)\s*$") { $ok = $true }
  }
  if ($ok) { Say "The panel is in the Thread network." -ForegroundColor Green } else { Say "No router/child role yet. Check in HA (Thread integration) after a few minutes, or run -Stage Join again." -ForegroundColor Yellow }
  Run-Py @("cli.py","nspguard","neighbor table") | Out-Null
  Cleanup-Panel
}

# ---------------------------------------------------------------- Sensors
function Stage-Sensors {
  Step "MQTT sensors (light, proximity, status)"
  Connect-Panel
  if ((Adb-Su "grep -c 'disabled for OpenThread' /vendor/bin/siliconlabs_host/run.sh") -notmatch "^[1-9]") { Die "the Sonoff daemon must be disabled first (this happens in -Stage Flash)" }
  $name  = Slug (Read-Host "Panel name without spaces, e.g. livingroom (letters/digits/_)")
  if (-not $name) { Die "empty name" }
  $label = Read-Host "Display name in HA, e.g. Office"
  if ($label -match '["\\\r\n]') { Die "illegal characters in the display name" }
  $mhost = Read-Host "MQTT broker address (IP or name)"
  $mport = Read-Host "MQTT port [1883]"; if (-not $mport) { $mport = "1883" }
  $muser = Read-Host "MQTT user"
  $msec  = Read-Host "MQTT password" -AsSecureString
  $mpass = [System.Net.NetworkCredential]::new("", $msec).Password
  foreach ($v in @($mhost,$mport,$muser,$mpass)) { if ($v -match "[\r\n]" -or -not $v) { Die "invalid value (empty or contains a newline)" } }
  if ($mport -notmatch '^\d+$') { Die "the port must be a number" }

  $tmp = Join-Path $env:TEMP ("nsp_kit_" + [guid]::NewGuid().ToString("N"))
  New-Item -ItemType Directory -Path $tmp | Out-Null
  try {
    $conf = (Get-Content (Join-Path $Kit "panel\light.conf.template") -Raw).Replace("@NAME@",$name).Replace("@LABEL@",$label)
    Write-LF (Join-Path $tmp "light.conf.$name") $conf
    Write-LF (Join-Path $tmp "mqcred.tmp") "-h $mhost`n-p $mport`n-u $muser`n-P $mpass`n"
    foreach ($f in "light_mqtt.sh","status_mqtt.sh","filter.awk","uart_parse.awk","deploy_panel.sh") { Adb-Push (Join-Path $Kit "panel\$f") "/data/local/tmp/$f" }
    Adb-Push (Join-Path $tmp "light.conf.$name") "/data/local/tmp/light.conf.$name"
    Adb-Push (Join-Path $tmp "mqcred.tmp") "/data/local/tmp/mqcred.tmp"
  } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue; $mpass = $null }
  Say (Adb-Su "sh /data/local/tmp/deploy_panel.sh $name")
  Adb-Sh "rm -f /data/local/tmp/mqcred.tmp /data/local/tmp/deploy_panel.sh" | Out-Null

  Confirm-Typed "AUTOSTART" "This will add the sensor start-up to /vendor/bin/siliconlabs_host/run.sh (already disabled) so the sensors start after a panel reboot. It briefly remounts /vendor read-write."
  Adb-Push (Join-Path $Kit "panel\install_autostart.sh") "/data/local/tmp/install_autostart.sh"
  Say (Adb-Su "sh /data/local/tmp/install_autostart.sh")
  Adb-Su "rm -f /data/local/tmp/install_autostart.sh" | Out-Null
  Say ""
  Say "Done. A device 'NSPanel $label' should appear in HA (MQTT). If there are no entities after about a minute, check /data/local/nspanel_light/light.log on the panel."
}

switch ($Stage) {
  "Check"   { Stage-Check }
  "Probe"   { Stage-Probe }
  "Flash"   { Stage-Flash }
  "Join"    { Stage-Join }
  "Sensors" { Stage-Sensors }
  "All"     { Stage-Check; Stage-Probe; Stage-Flash; Stage-Join; Stage-Sensors }
}
