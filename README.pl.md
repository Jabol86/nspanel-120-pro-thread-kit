# NSPanel Pro 120: router Thread (eksperymentalne)

🇬🇧 **English version: [README.md](README.md)**

⬇️ **Pobierz: [nspanel-120-pro-thread-kit-v1.0.0.zip](https://github.com/Jabol86/nspanel-120-pro-thread-kit/raw/main/download/nspanel-120-pro-thread-kit-v1.0.0.zip)**

To wariant projektu **[pnaklicki/nspanel-pro-thread-kit](https://github.com/pnaklicki/nspanel-pro-thread-kit)** (autor: pnaklicki, licencja MIT),
dopasowany do **Sonoff NSPanel Pro 120**. Zmienia wbudowane radio panelu (Silicon Labs EFR32MG21) z Zigbee na **router Thread**
(OpenThread FTD), który rozszerza Twoją istniejącą sieć Thread.

Firmware, narzędzia do radia i cała metoda to praca autora oryginału. Ten wariant zmienia tylko kroki po stronie Androida.
Instrukcja budowania firmware i szczegóły dotyczące Gen1 są w [oryginalnym repozytorium](https://github.com/pnaklicki/nspanel-pro-thread-kit).

> **To jest router Thread, a nie router graniczny (border router) i nie urządzenie Matter.** Panel dołącza do istniejącej sieci Thread
> (potrzebny jest router graniczny, np. dodatek OpenThread Border Router w Home Assistant) i przekazuje ruch innych urządzeń Thread.
> Nie łączy sieci Thread z Wi-Fi/LAN.

## ⚠️ Ostrzeżenie

> **Zastrzeżenie: robisz to na własne ryzyko.** Autor tego repozytorium nie ponosi odpowiedzialności za jakiekolwiek uszkodzenia,
> w tym „zbrickowanie” (trwałe uszkodzenie) radia lub panelu, utratę danych, utratę gwarancji, awarię sieci ani inne szkody
> w Twoich urządzeniach. Wszystko udostępniane jest „tak jak jest”, bez żadnej gwarancji.

- **Eksperymentalne. Przetestowane tylko na jednym NSPanel Pro 120.** Napisane z pomocą AI (Claude, Anthropic). Bez gwarancji, na własne ryzyko.
- **Zigbee na panelu przestaje działać na stałe.** Firmware Zigbee radia jest nadpisywany w etapie `Probe` i nie ma go w paczce.
- Przy błędzie można uszkodzić radio. Przeczytaj kod, zanim go uruchomisz.
- Root i ADB po sieci bez uwierzytelnienia osłabiają bezpieczeństwo panelu. Trzymaj go w zaufanej sieci.

## Czego oczekuje ten wariant

Oryginalny kit wymaga fabrycznego stosu Zigbee Sonoff (`/vendor/bin/siliconlabs_host/run.sh`). Testowany NSPanel Pro 120 go nie miał.
Radio obsługiwał **mostek Zigbee uruchomiony w Termuxie**:

- `bridge-cube` (zigbee-herdsman, adapter `ember`, w radiu EmberZNet 8.0.2 / EZSP v14) na `/dev/ttyS5`,
- uruchamiany przez usługę runit Termuxa `cube` (`/data/data/com.termux/files/usr/var/service/cube`) przez `pm2-runtime`.

Jeśli Twój panel ma fabryczny stos Sonoff, użyj oryginalnego kitu (pamiętając, że na 120 nie był testowany).

Pozostałe wymagania są takie jak w oryginale: panel z rootem, bez fabrycznego launchera, z ADB po sieci (`adb connect <IP>:5555`),
na komputerze `adb` i **Python 3.11+**, a w Home Assistant działająca sieć Thread.

## Sprzęt testowanego NSPanel Pro 120

| | |
|---|---|
| Platforma | Rockchip PX30 (`rk3326`, model `px30_evb`), Android 8.1.0, firmware 4.10.0 |
| Port radia | `/dev/ttyS5`, 115200 baud |
| Bootloader radia | Gecko Bootloader v1.12.00 (taki sam jak w Gen1) |
| Piny UART radia | RX = PD0, TX = PD1, potwierdzone testem pinów (takie same jak w Gen1) |
| Ścieżka anteny | `SL_RAIL_ANTENNA_1` (oryginalny firmware) działa: ok. -81 dBm do najbliższego routera |

## Zmiany względem oryginału

| Plik | Zmiana |
|---|---|
| `install.py` | `Check` zamiast `run.sh` Sonoffa sprawdza busybox (`stty`, `nc`), usługę Termuxa `cube` i pokazuje, kto trzyma `/dev/ttyS5`. Przed rozmową z radiem zatrzymuje `cube` (do restartu) i przerywa, jeśli port nadal jest zajęty. `Flash` wyłącza autostart `cube` zamiast zmieniać `run.sh` Sonoffa. Nowy etap `Status` (tylko odczyt). `Sensors` jest wyłączony. Na początku uruchamia `adb start-server` (naprawia zawieszanie na Windowsie). |
| `panel/stop_cube_now.sh` | nowy: zatrzymuje usługę `cube` i pozostałe procesy `pm2-runtime` / `bridge-cube`, pokazuje, kto trzyma `/dev/ttyS5` |
| `panel/disable_cube.sh` | nowy: wyłącza autostart `cube` (tworzy plik `down` usługi runit) |
| `panel/restore_cube.sh` | nowy: cofa `disable_cube.sh` |
| `tools/bridge_long.sh` | dodane `-crtscts`: `bridge-cube` zostawia włączoną sprzętową kontrolę przepływu, a firmware Thread jej nie używa |

Bez zmian: oba pliki firmware (te same sumy SHA256, patrz `firmware/SHA256SUMS.txt`), narzędzia bootloadera / XMODEM / testu pinów / CLI,
zabezpieczenia (wymagany Gecko Bootloader v1.12 i wynik `NSPROBE OK RX=PD0 TX=PD1`) oraz etap `Join`.

## Instrukcja krok po kroku (Windows)

### 0. Przygotowanie
1. Zainstaluj **Python 3.12**: `winget install -e --id Python.Python.3.12` (albo instalator z python.org z zaznaczonym „Add python.exe to PATH”).
   Zamknij i otwórz PowerShell ponownie, potem sprawdź: `python --version`.
2. Zainstaluj **adb** (Android platform-tools) i dodaj go do PATH.
3. Pobierz gotową paczkę **[nspanel-120-pro-thread-kit-v1.0.0.zip](https://github.com/Jabol86/nspanel-120-pro-thread-kit/raw/main/download/nspanel-120-pro-thread-kit-v1.0.0.zip)** (jest też w folderze `download/`) i rozpakuj ją, np. do `C:\nspanel-120-pro-thread-kit`.
4. Sprawdź adres IP panelu (w routerze albo przez `adb devices`, jeśli już się z nim łączyłeś).

### 1. Połączenie z panelem
W PowerShell, w folderze z repo:
```
adb start-server
adb connect <IP>:5555
adb -s <IP>:5555 shell "su -c id"
```
Ostatnie polecenie musi zwrócić `uid=0(root)`.

### 2. Etapy instalatora
Uruchamiaj je po kolei i czytaj wynik każdego, zanim przejdziesz dalej:
```
python install.py --panel-ip <IP> --stage Check
python install.py --panel-ip <IP> --stage Probe
python install.py --panel-ip <IP> --stage Flash
python install.py --panel-ip <IP> --stage Join
python install.py --panel-ip <IP> --stage Status
```

| Etap | Co robi | Trwałe? |
|---|---|---|
| `Check` | root, `/dev/ttyS5`, busybox, usługa `cube`, kto używa radia, czujnik światła | Nie |
| `Probe` | zatrzymuje `cube`, wprowadza radio w bootloader (EZSP), sprawdza Gecko Bootloader v1.12, wgrywa program testowy pinów. Oczekiwany wynik: `NSPROBE OK RX=PD0 TX=PD1`. Potwierdzenie: wpisz `PROBE`. | **Tak: firmware Zigbee zostaje nadpisany** |
| `Flash` | wgrywa firmware OpenThread, sprawdza CLI, wyłącza autostart `cube`. Potwierdzenie: wpisz `FLASH`. | **Tak** |
| `Join` | pyta o dataset Thread (ukryte wpisywanie), uruchamia Thread, czeka na stan router/child | dataset zapisany w radiu |
| `Status` | pokazuje `state`, `txpower`, `channel`, tabelę sąsiadów i routerów | Nie |

Przy pierwszym etapie, który rozmawia z radiem, instalator tworzy folder `.venv` i pobiera narzędzia (`bellows`, `universal-silabs-flasher`).
To trwa kilka minut i wymaga internetu. **W trakcie `Probe` i `Flash` nie przerywaj (bez Ctrl+C) i nie odłączaj zasilania.**

**Nigdy nie flashuj, jeśli test nie pokazał `NSPROBE OK RX=PD0 TX=PD1`.** Jeśli bootloader nie jest w wersji v1.12, nic nie zostaje wgrane:
odłącz panel od zasilania na chwilę, a mostek Zigbee wróci.

### 3. Dataset Thread (etap Join)
Home Assistant → Ustawienia → Urządzenia i usługi → Thread → Konfiguruj → Twoja sieć → „Informacje o sieci” → aktywny zestaw danych (TLV).
Wklej go w PowerShell prawym przyciskiem myszy, gdy instalator o niego poprosi (tekst będzie niewidoczny).
Dataset zawiera klucz sieci: **nie wklejaj go na czatach, w issues ani w logach.**

### 4. Sprawdzenie
- `Status` powinien pokazać `state: router` (przez pierwsze minuty może być `child`).
- Home Assistant nie pokazuje zwykłych routerów Thread na liście. W konsoli routera granicznego (np. `ot-ctl router table` w dodatku OTBR
  albo konsola OpenThread w SMLIGHT SLZB) panel widać w `router table` pod jego extended MAC.
- Mapa sieci w Home Assistant powstaje z urządzeń Matter, więc panelu na niej nie ma.
- Restart przez `adb reboot` nie resetuje radia (brak linii reset). Żeby sprawdzić zimny start, odłącz zasilanie na ok. 10 s.

### Problemy (Windows)
- **Instalator wisi na pierwszej linii albo pisze `cannot connect`:** zawieszony serwer adb. W PowerShell:
  `netstat -ano | findstr :5037` pokaże jego PID. Zatrzymaj go przez `Stop-Process -Id <PID> -Force`
  (jeśli brak dostępu, uruchom PowerShell jako administrator), potem znowu `adb start-server` i `adb connect <IP>:5555`.
- **`python` otwiera Microsoft Store:** zainstaluj Pythona (patrz krok 0) i otwórz PowerShell ponownie.
- **Polecenia `which`, `busybox` itp. „nie są rozpoznawane”:** wpisujesz je w Windowsie zamiast na panelu.
  Najpierw `adb -s <IP>:5555 shell`, potem `su`. Znak zachęty musi kończyć się na `#`.

## Cofanie zmian
- Autostart mostka Zigbee: uruchom `panel/restore_cube.sh` na panelu jako root. Ma to sens tylko z firmware Zigbee (EZSP) w radiu,
  a tego nie ma w paczce.

## Licencja i autorzy
Licencja MIT, patrz `LICENSE`. Oryginał © 2026 pnaklicki: https://github.com/pnaklicki/nspanel-pro-thread-kit.
Skompilowany firmware powstał z komponentów na własnych licencjach (Silicon Labs Simplicity SDK, OpenThread, silabs-firmware-builder
i rozszerzenie watchdog od Nabu Casa). Licencja MIT ich nie obejmuje; jeśli rozpowszechniasz firmware, przestrzegaj ich warunków.
Źródła firmware i pliki do budowania są w `source/`.
Projekt nie jest powiązany z Sonoff/ITEAD, Silicon Labs, Nabu Casa ani SMLIGHT.
