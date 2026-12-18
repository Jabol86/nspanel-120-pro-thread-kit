# NSPanel Pro Gen1 -> router Thread (OpenThread) + czujniki MQTT.   Szczegoly: README.md
#
# Uzycie (PowerShell, na komputerze z adb i Pythonem 3.10+):
#   powershell -ExecutionPolicy Bypass -File .\install.ps1 -PanelIp <IP panelu> -Stage Check
#   ... -Stage Probe      sonda pinow (bezpieczna, nic nie zmienia na stale)
#   ... -Stage Flash      wgranie firmware Thread (po sondzie!)
#   ... -Stage Join       dolaczenie do sieci Thread (potrzebny dataset TLV)
#   ... -Stage Sensors    czujniki swiatla/zblizenia/statusu przez MQTT
#   ... -Stage All        wszystko po kolei, z pytaniem przed kazdym etapem
#
# Zadne dane (IP, klucze, hasla) nie sa zapisane w paczce. Wszystko podajesz sam, w trakcie.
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
  $a = Read-Host "Aby kontynuowac wpisz $word (cokolwiek innego przerywa)"
  if ($a -ne $word) { Die "przerwano na Twoje zyczenie, nic dalej nie zmieniono" }
}
function Adb-Sh($cmd)   { (& adb -s $Adb shell $cmd 2>&1 | Out-String).Trim() }
function Adb-Su($cmd)   { (& adb -s $Adb shell "su -c '$cmd'" 2>&1 | Out-String).Trim() }
function Adb-Push($local, $remote) { & adb -s $Adb push $local $remote 2>&1 | Out-Null }
function Slug($s) { return ($s.ToLower() -replace '[^a-z0-9_]','') }

function Ensure-Tools {
  if (-not (Get-Command adb -ErrorAction SilentlyContinue)) { Die "brak adb w PATH (Android platform-tools)" }
  if (-not (Get-Command python -ErrorAction SilentlyContinue)) { Die "brak Pythona 3.10+ w PATH" }
  if (-not (Test-Path $Py)) {
    Step "Tworze srodowisko Pythona (.venv) i instaluje narzedzia do bootloadera"
    & python -m venv $Venv
    & $Py -m pip install --quiet bellows==1.3.0 universal-silabs-flasher==1.3.0
    if ($LASTEXITCODE -ne 0) { Die "pip nie zainstalowal bellows/universal-silabs-flasher" }
  }
}
function Connect-Panel {
  for ($i=0; $i -lt 5; $i++) {
    & adb connect $Adb 2>&1 | Out-Null; Start-Sleep 2
    if ((& adb -s $Adb get-state 2>$null) -match "device") { return }
  }
  Die "nie moge polaczyc sie z $Adb (ADB przez siec: port 5555 musi byc otwarty)"
}
function Write-LF($path, $text) {
  [IO.File]::WriteAllText($path, ($text -replace "`r`n","`n"), (New-Object Text.UTF8Encoding $false))
}

# Jedno polaczenie TCP = jedno uruchomienie mostu na panelu, wiec przed kazdym poleceniem startujemy go od nowa.
function Start-Bridge {
  Adb-Su "sh /data/local/tmp/kill_bridge.sh" | Out-Null
  Start-Sleep 2
  Start-Process adb -ArgumentList '-s',$Adb,'shell','sh /data/local/tmp/bridge.sh' -WindowStyle Hidden
  Start-Sleep 4
}
function Run-Py([string[]]$pyArgs) {
  Start-Bridge
  $out = & $Py (Join-Path $Kit ("tools\" + $pyArgs[0])) @($pyArgs[1..($pyArgs.Length-1)]) 2>&1 | Out-String
  Write-Host $out
  return $out
}
function Prepare-Bridge {
  Adb-Push (Join-Path $Kit "tools\bridge_long.sh") "/data/local/tmp/bridge.sh"
  Adb-Push (Join-Path $Kit "panel\kill_bridge.sh") "/data/local/tmp/kill_bridge.sh"
  Adb-Push (Join-Path $Kit "panel\stop_sonoff_now.sh") "/data/local/tmp/stop_sonoff_now.sh"
  # uwolnij port radia (tylko do restartu): NSPanel Tools i demon Zigbee Sonoff
  Adb-Sh "pm disable-user --user 0 com.seaky.nspanelpro.tools" | Out-Null
  Adb-Su "sh /data/local/tmp/stop_sonoff_now.sh" | Out-Null
}
function Cleanup-Panel {
  Adb-Su "sh /data/local/tmp/kill_bridge.sh; rm -f /data/local/tmp/bridge.sh /data/local/tmp/kill_bridge.sh /data/local/tmp/stop_sonoff_now.sh" | Out-Null
}
$RecoverHint = "Jesli radio nadal ma Zigbee i chcesz wrocic do fabrycznego dzialania: adb -s $Adb shell pm enable com.seaky.nspanelpro.tools, potem restart panelu."

# ---------------------------------------------------------------- Check
function Stage-Check {
  Step "Kontrola panelu (nic nie zmienia)"
  Connect-Panel
  Say ("Model/platforma : " + (Adb-Sh "getprop ro.product.model") + " / " + (Adb-Sh "getprop ro.board.platform") + " / Android " + (Adb-Sh "getprop ro.build.version.release"))
  $id = Adb-Su "id -u"
  if ($id -ne "0") { Die "brak roota (su). To narzedzie wymaga panelu z dzialajacym su (userdebug)." }
  Say "Root           : OK"
  if (-not ((Adb-Sh "ls /dev/ttyS5 2>&1") -match "/dev/ttyS5$")) { Die "brak /dev/ttyS5 - to nie wyglada na NSPanel Pro Gen1" }
  Say "Port radia     : /dev/ttyS5 OK"
  if (-not ((Adb-Su "ls /vendor/bin/siliconlabs_host/run.sh 2>&1") -match "run.sh$")) { Die "brak /vendor/bin/siliconlabs_host/run.sh - nie znaleziono stosu Sonoff, nie ten sprzet" }
  Say "Stos Sonoff    : znaleziony"
  $sens = Adb-Sh "dumpsys sensorservice | grep -c 'Light sensor: last'"
  Say ("Czujnik swiatla w Androidzie: " + $(if ($sens -ge 1) {"widoczny"} else {"NIEWIDOCZNY (kiosk musi go uzywac, inaczej etap Sensors nie dziala)"}))
  Say ""
  Say "Kontrola zakonczona. Nastepny krok: -Stage Probe"
}

# ---------------------------------------------------------------- Probe
function Stage-Probe {
  Step "Sonda pinow radia (bezpieczna)"
  Ensure-Tools; Connect-Panel
  Confirm-Typed "SONDA" ("Sonda wylaczy na czas testu Zigbee panelu (NSPanel Tools + demon Sonoff) i na chwile wprowadzi radio w tryb bootloadera.`nJesli sonda sie nie powiedzie, Zigbee wroci po: adb pm enable ... i restarcie panelu.")
  Prepare-Bridge
  Say "Wchodze do bootloadera radia (EZSP -> launchStandaloneBootloader)..."
  Run-Py @("probe_host.py","enter") | Out-Null     # blad jest OK, gdy radio juz jest w bootloaderze
  $menu = Run-Py @("xm.py","menu")
  if ($menu -notmatch "Gecko Bootloader v1\.12") { Cleanup-Panel; Die "bootloader to nie Gecko Bootloader v1.12.x - NIE WGRYWAJ firmware. Odpowiedz bootloadera pokazana wyzej.`n$RecoverHint" }
  Say "Bootloader: Gecko Bootloader v1.12 - zgodny."
  Say "Wgrywam sonde pinow..."
  $up = Run-Py @("xm.py","upload",(Join-Path $Kit "firmware\nspanel_probe_flash.gbl"))
  if ($up -notmatch "AFTER EOT") { Cleanup-Panel; Die "wgranie sondy sie nie powiodlo (patrz wyzej)" }
  Say "Uruchamiam sonde i nasluchuje (do ~90 s)..."
  $res = Run-Py @("probe_host.py","runlisten")
  if ($res -match "NSPROBE OK RX=PD0 TX=PD1") {
    Say ""; Say "WYNIK SONDY: piny zgodne (RX=PD0, TX=PD1). Mozna wgrac firmware Thread." -ForegroundColor Green
    Run-Py @("xm.py","menu") | Out-Null
  } else {
    Run-Py @("xm.py","menu") | Out-Null
    Cleanup-Panel
    Die "SONDA NIE POTWIERDZILA pinow RX=PD0/TX=PD1. NIE WGRYWAJ firmware Thread: przy zlych pinach radio zamilknie i nie wroci. Zglos wynik (sekcja RESULT wyzej) i model panelu.`n$RecoverHint"
  }
  Cleanup-Panel
}

# ---------------------------------------------------------------- Flash
function Stage-Flash {
  Step "Wgranie firmware Thread"
  Ensure-Tools; Connect-Panel
  Confirm-Typed "WGRAJ" "Wgram firmware OpenThread na radio MG21. Dzialaj tylko po udanej sondzie, na panelu Gen1. Przerwanie zasilania w trakcie moze wymagac ponownego wgrania."
  Prepare-Bridge
  $menu = Run-Py @("xm.py","menu")
  if ($menu -notmatch "Gecko Bootloader v1\.12") {
    Say "Radio nie jest w bootloaderze - probuje do niego wejsc..."
    Run-Py @("probe_host.py","enter") | Out-Null
    $menu = Run-Py @("xm.py","menu")
    if ($menu -notmatch "Gecko Bootloader v1\.12") { Cleanup-Panel; Die "nie udalo sie wejsc do bootloadera v1.12, nic nie wgrano" }
  }
  $up = Run-Py @("xm.py","upload",(Join-Path $Kit "firmware\nspanel_ot_ftd_v2_flash.gbl"))
  if ($up -notmatch "AFTER EOT") { Cleanup-Panel; Die "wgranie nie zakonczylo sie powodzeniem. Radio zostaje w bootloaderze - uruchom -Stage Flash ponownie." }
  $cli = Run-Py @("cli.py","--run","version","nspguard","state")
  if ($cli -notmatch "OpenThread") { Cleanup-Panel; Die "radio nie odpowiada jak OpenThread po wgraniu. Uruchom -Stage Flash ponownie." }
  Say "Firmware dziala (OpenThread CLI odpowiada)." -ForegroundColor Green
  Say "Wylaczam na stale demon Zigbee Sonoff (kopia: run.sh.nspanel-orig)..."
  Adb-Push (Join-Path $Kit "panel\disable_sonoff_zstack.sh") "/data/local/tmp/disable_sonoff_zstack.sh"
  Say (Adb-Su "sh /data/local/tmp/disable_sonoff_zstack.sh")
  Adb-Su "rm -f /data/local/tmp/disable_sonoff_zstack.sh" | Out-Null
  Cleanup-Panel
  Say "Nastepny krok: -Stage Join"
}

# ---------------------------------------------------------------- Join
function Stage-Join {
  Step "Dolaczenie do sieci Thread"
  Ensure-Tools; Connect-Panel
  Say "Potrzebny jest aktywny dataset Thread (TLV) Twojej sieci."
  Say "W Home Assistant: Ustawienia -> Urzadzenia i uslugi -> Thread -> Twoja siec -> 'Pokaz dane uwierzytelniajace' (lub kopiowanie TLV)."
  Say "TLV zawiera klucz sieci. Nie jest nigdzie zapisywany, tylko wysylany do radia."
  $sec = Read-Host "Wklej dataset TLV (hex)" -AsSecureString
  $tlv = [System.Net.NetworkCredential]::new("", $sec).Password.Trim()
  if ($tlv -notmatch '^[0-9a-fA-F]{100,}$' -or ($tlv.Length % 2) -ne 0) { Die "to nie wyglada na poprawny dataset TLV (hex, minimum 100 znakow, parzysta liczba)" }
  Prepare-Bridge
  $env:NSP_TLV = $tlv
  try {
    Run-Py @("cli.py","--run","dataset set active `$NSP_TLV","ifconfig up","thread start","state@5") | Out-Null
  } finally { Remove-Item Env:\NSP_TLV -ErrorAction SilentlyContinue; $tlv = $null }
  Say "Czekam na dolaczenie (do ok. 3 min)..."
  $ok = $false
  for ($i=0; $i -lt 12 -and -not $ok; $i++) {
    Start-Sleep 15
    $st = Run-Py @("cli.py","state")
    if ($st -match "(?m)^\s*(router|leader|child)\s*$") { $ok = $true }
  }
  if ($ok) { Say "Panel jest w sieci Thread." -ForegroundColor Green } else { Say "Nie widze jeszcze roli router/child. Po kilku minutach sprawdz w HA (integracja Thread) albo uruchom -Stage Join ponownie." -ForegroundColor Yellow }
  Run-Py @("cli.py","nspguard","neighbor table") | Out-Null
  Cleanup-Panel
}

# ---------------------------------------------------------------- Sensors
function Stage-Sensors {
  Step "Czujniki MQTT (swiatlo, zblizenie, status)"
  Connect-Panel
  if ((Adb-Su "grep -c 'disabled for OpenThread' /vendor/bin/siliconlabs_host/run.sh") -notmatch "^[1-9]") { Die "najpierw musi byc wylaczony demon Sonoff (konczy sie to w -Stage Flash)" }
  $name  = Slug (Read-Host "Nazwa panelu bez spacji, np. salon (litery/cyfry/_)")
  if (-not $name) { Die "pusta nazwa" }
  $label = Read-Host "Nazwa wyswietlana w HA, np. Biuro"
  if ($label -match '["\\\r\n]') { Die "niedozwolone znaki w nazwie wyswietlanej" }
  $mhost = Read-Host "Adres brokera MQTT (IP lub nazwa)"
  $mport = Read-Host "Port MQTT [1883]"; if (-not $mport) { $mport = "1883" }
  $muser = Read-Host "Uzytkownik MQTT"
  $msec  = Read-Host "Haslo MQTT" -AsSecureString
  $mpass = [System.Net.NetworkCredential]::new("", $msec).Password
  foreach ($v in @($mhost,$mport,$muser,$mpass)) { if ($v -match "[\r\n]" -or -not $v) { Die "niepoprawna wartosc (pusta lub z nowa linia)" } }
  if ($mport -notmatch '^\d+$') { Die "port musi byc liczba" }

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

  Confirm-Typed "AUTOSTART" "Wpisze start czujnikow do /vendor/bin/siliconlabs_host/run.sh (juz wylaczonego), zeby wstawaly po restarcie panelu. Wymaga chwilowego remontu /vendor w tryb zapisu."
  Adb-Push (Join-Path $Kit "panel\install_autostart.sh") "/data/local/tmp/install_autostart.sh"
  Say (Adb-Su "sh /data/local/tmp/install_autostart.sh")
  Adb-Su "rm -f /data/local/tmp/install_autostart.sh" | Out-Null
  Say ""
  Say "Gotowe. W HA (MQTT) powinno pojawic sie urzadzenie 'NSPanel $label'. Jesli nie ma encji po ok. minucie, zobacz /data/local/nspanel_light/light.log na panelu."
}

switch ($Stage) {
  "Check"   { Stage-Check }
  "Probe"   { Stage-Probe }
  "Flash"   { Stage-Flash }
  "Join"    { Stage-Join }
  "Sensors" { Stage-Sensors }
  "All"     { Stage-Check; Stage-Probe; Stage-Flash; Stage-Join; Stage-Sensors }
}
