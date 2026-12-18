# NSPanel Pro Gen1: router Thread + czujniki MQTT

Zestaw przerabia wbudowane radio Sonoff NSPanel Pro **Gen1** (Silicon Labs EFR32MG21A020F768IM32, sprawdzony jest sam uklad; numeru modulu nie znamy) z Zigbee na **router Thread** (OpenThread FTD)
i dokłada do panelu czujniki MQTT dla Home Assistant: światło, zbliżenie i diagnostykę.

> **To Thread, nie Matter.** Panel zostaje routerem w Twojej sieci Thread. Matter na tym układzie nie jest możliwy.

## ⚠️ Ostrzeżenie: kod nie jest bezpieczny ani w pełni przetestowany

- **Kod napisał autor z pomocą AI** (Claude, Anthropic): autor go tworzył i sprawdzał na własnych panelach, a AI pomagało w pisaniu. Duża część skryptów i dokumentacji powstała z jej udziałem. Kod nie przeszedł niezależnego przeglądu ani audytu.
- **`install.ps1` nie został przetestowany od początku do końca** na żywym panelu. Poszczególne kroki były wykonywane ręcznie na czterech panelach, ale sam skrypt jako całość nie.
- **Nie ma żadnej gwarancji.** Wszystko jest udostępnione „tak jak jest”, na Twoje wyłączne ryzyko. Autor ani AI nie odpowiadają za uszkodzony sprzęt, utratę danych, gwarancji ani za zepsutą sieć.
- **Możesz zepsuć panel.** Wgranie firmware do radia, zmiany w `/vendor` i autostart są ingerencją w system. Błąd może zostawić radio bez łączności, a bez dostępu do linii reset/SWD odzyskanie bywa niemożliwe. Zrób, co się da, przed rozpoczęciem: zapisz stan panelu i miej plan awaryjny.
- **Kod robi rzeczy ryzykowne z założenia:** wyłącza stos Sonoff, uruchamia `su`, pracuje przez ADB bez uwierzytelnienia (port 5555), zapisuje dane logowania do brokera w pliku na panelu.
- **Nie uruchamiaj niczego, czego nie przeczytałeś.** Przejrzyj skrypty (`install.ps1`, `panel/*.sh`, `tools/*.py`) i sprawdź sumy `firmware/SHA256SUMS.txt` zanim cokolwiek wgrasz. Firmware jest binarką, której treści nie da się łatwo zweryfikować; zbuduj ją ze źródeł z `source/`, jeśli chcesz mieć pewność.
- Nie używaj tego na panelu, na którym polegasz (alarm, ogrzewanie), dopóki nie sprawdzisz zachowania na panelu testowym.
- Projekt nie jest powiązany z firmami Sonoff/ITEAD, Silicon Labs ani Nabu Casa. Nazwy należą do ich właścicieli.

## Ostrzeżenia techniczne (przeczytaj, zanim zaczniesz)

- Zestaw był sprawdzony **tylko na czterech panelach Gen1 z jednej serii**. Inna rewizja sprzętu może mieć inne piny albo bootloader.
  Dlatego etap `Probe` blokuje wgranie firmware, jeśli piny lub bootloader się nie zgadzają.
- Wgrywasz firmware do radia na własne ryzyko. Przy złych pinach radio zamilknie, a bez linii reset i SWD nie wróci do bootloadera.
- Po przeróbce **Zigbee panelu przestaje działać** (to radio staje się Thread). Nie używaj tego, jeśli korzystasz z panelu jako routera Zigbee.
- Panel musi mieć działające `su` (wersja userdebug) i włączone ADB po sieci (port 5555). Zestaw niczego nie zmienia w zabezpieczeniach poza tym, co opisano niżej.
- Etapy są rozdzielone, a każdy z tych, które coś zmieniają, wymaga wpisania słowa potwierdzenia.

## Wymagany root (obowiązkowy)

Zestaw **wymaga roota na panelu** i sam go nie zapewnia. Bez roota nie dostaniesz się do portu radia (`/dev/ttyS5`), nie wgrasz firmware, nie wyłączysz stosu Sonoff ani nie zainstalujesz autostartu.

- Autor uzyskał root i ADB po sieci za pomocą projektu **nspanel_pro_roottool_apk**: https://github.com/seaky/nspanel_pro_roottool_apk . Ten zestaw nie zawiera tego narzędzia, nie instaluje go i nie jest z nim powiązany. Jeśli chcesz tej samej drogi, przeczytaj jego opis i kod, a użycie jest na Twoje ryzyko (to osobny projekt, z własnymi zagrożeniami).
- **Panel musi być debloatowany** (odchudzony z fabrycznego oprogramowania): fabryczny launcher Sonoffa usunięty, a w jego miejsce wgrany własny, zgodnie z instrukcją dostępną w repozytorium powyżej. Zestaw zakłada panel w tym stanie i nie robi tego za Ciebie. Nie testowano go na panelu z fabrycznym oprogramowaniem.
- **Aplikacje Sonoff i NSPanel Pro Tools powinny być usunięte** z panelu (zgodnie z tą samą instrukcją). Skrypt z założenia i tak próbuje je wyłączyć (`pm disable-user`), żeby zwolnić port radia na czas pracy. Jeśli ich już nie ma, to krok nic nie robi. Nie sprawdzano jednak, jak skrypt zachowa się na panelu, na którym tych aplikacji nie ma.
- Po przeróbce zawsze sprawdź, że `su` nadal działa (patrz niżej).
- Sprawdź ręcznie, zanim zaczniesz:

```powershell
adb connect <IP>:5555
adb -s <IP>:5555 shell su -c id
```

  Wynik z `uid=0(root)` oznacza, że można iść dalej. Błąd lub brak `su` oznacza, że ten zestaw na tym panelu nie zadziała. Etap `Check` robi to samo automatycznie.
- Root i otwarte ADB bez uwierzytelnienia obniżają bezpieczeństwo panelu. Trzymaj panele w zaufanej sieci i nie wystawiaj portu 5555 poza nią.

## Wymagania

- Windows z PowerShell, `adb` w PATH (Android platform-tools), Python 3.10+ w PATH.
- Panel w tej samej sieci, ADB po sieci: `adb connect <IP>:5555` musi działać.
- Home Assistant z integracją Thread (do pobrania datasetu) i brokerem MQTT (do czujników).
- Panel debloatowany (patrz sekcja o roocie). Do czujników światła i zbliżenia na panelu musi działać aplikacja, która z nich korzysta (inaczej Android nie podaje odczytów).

## Użycie

Uruchamiaj z folderu zestawu. `<IP>` to adres Twojego panelu.

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -PanelIp <IP> -Stage Check
powershell -ExecutionPolicy Bypass -File .\install.ps1 -PanelIp <IP> -Stage Probe
powershell -ExecutionPolicy Bypass -File .\install.ps1 -PanelIp <IP> -Stage Flash
powershell -ExecutionPolicy Bypass -File .\install.ps1 -PanelIp <IP> -Stage Join
powershell -ExecutionPolicy Bypass -File .\install.ps1 -PanelIp <IP> -Stage Sensors
```

`-Stage All` robi wszystko po kolei, ale lepiej iść etapami i patrzeć na wynik każdego.

| Etap | Co robi | Zmienia coś na stałe? |
|---|---|---|
| `Check` | sprawdza root, port radia, stos Sonoff, widoczność czujnika światła | nie |
| `Probe` | wyłącza do restartu aplikację używającą radia i demon Zigbee, wchodzi do bootloadera, sprawdza wersję 1.12 i wgrywa sondę pinów. Oczekiwany wynik: `NSPROBE OK RX=PD0 TX=PD1` | nie (sonda sama wraca do bootloadera) |
| `Flash` | wgrywa firmware OpenThread, po sukcesie wyłącza na stałe demon Sonoff (kopia: `run.sh.nspanel-orig`) | **tak** |
| `Join` | wysyła dataset TLV do radia, uruchamia Thread i czeka na rolę router/child | zapis datasetu w pamięci radia |
| `Sensors` | pyta o nazwę panelu i dane brokera, wdraża czujniki i (po potwierdzeniu) autostart | zapis plików w `/data/local/nspanel_light` i w `run.sh` |

**Sondy nie pomijaj.** Jeśli wynik nie jest `NSPROBE OK RX=PD0 TX=PD1`, nie wgrywaj firmware.

### Dataset Thread (etap Join)

W HA: Ustawienia → Urządzenia i usługi → Thread → Twoja sieć → pokaż dane uwierzytelniające i skopiuj TLV (zwykły hex).
TLV zawiera klucz sieci. Skrypt czyta go jako ukryte pole, przekazuje do radia przez zmienną środowiskową i niczego nie zapisuje.
Nie wklejaj TLV do czatów, zgłoszeń ani logów.

### Czujniki MQTT (etap Sensors)

Tworzą urządzenie „NSPanel <nazwa>” w HA (wykrywanie MQTT):

- **Czujnik światła** (lx): mediana z 3 próbek, publikacja tylko przy realnej zmianie (≥ max(6 lx, 4%)), nie częściej niż co 2 s, tętno co 5 min.
- **Zbliżenie**: surowa wartość czujnika do automatyzacji (`numeric_state`), z progiem zmiany i ograniczeniem częstości.
- **Status** (kategoria diagnostyczna): rola Thread, sąsiedzi, dzieci, najlepszy RSSI, utrata pakietów IP, Wi‑Fi (RSSI, AP, kanał), czas startu, obciążenie, swap. Publikowane z histerezą, żeby nie zapychać bazy HA.

Dane logowania do brokera trafiają tylko do pliku `/data/local/nspanel_light/cfg/mosquitto_pub` na panelu (tryb 600). Skrypt nie zapisuje ich na dysku komputera na stałe.
Jeśli będziesz flashować radio ponownie, utwórz plik `/data/local/nspanel_light/no_uart` na panelu, żeby demon statusu nie zajmował portu radia.

## Co zmienia się na panelu

- `/vendor/bin/siliconlabs_host/run.sh`: podmieniony na wersję, która nie uruchamia stosu Sonoff (kopia: `run.sh.nspanel-orig`), a po `Sensors` także startuje demon czujników.
- Fabryczny `/system/bin/rootsudaemon.sh` nie jest ruszany.

### Cofanie

- Stos Sonoff: `panel/restore_sonoff_zstack.sh` (jako root), potem restart. Radio nadal będzie miało firmware Thread, więc Zigbee wróci tylko po przywróceniu fabrycznego firmware radia (nie ma go w tym zestawie).
- Czujniki: usuń `/data/local/nspanel_light` na panelu (autostart startuje demon tylko wtedy, gdy plik istnieje).

## Zawartość

| Ścieżka | Do czego |
|---|---|
| `install.ps1` | instalator z etapami |
| `firmware/` | firmware Thread (`nspanel_ot_ftd_v2_flash.gbl`), sonda pinów, sumy SHA256 |
| `tools/` | most UART→TCP, XMODEM, konsola CLI OpenThread, narzędzia GBL |
| `panel/` | skrypty uruchamiane na panelu (wyłączenie stosu Sonoff, demony czujników, autostart) |
| `source/` | źródła firmware i manifesty do Nabu Casa silabs-firmware-builder |

## Parametry sprzętu (nie zmieniać)

- UART radia: RX = PD0, TX = PD1, 115200, bez RTS/CTS. Port w Androidzie: `/dev/ttyS5`.
- Bootloader: Gecko Bootloader v1.12.00, aplikacja od 0x4000, NVM3 0xB4000–0xBE000.
- Antena `SL_RAIL_ANTENNA_1`, moc 9–10 dBm.
- Radio nie ma linii reset sterowanej z SoC.

## Zabezpieczenie przed pętlą awarii (w firmware)

Firmware liczy tylko awarie sprzętowe (watchdog, crash, flash, fatal, fault). Trzy awarie w ciągu 120 s od startu przełączają radio do bootloadera;
po 120 s stabilnej pracy licznik się zeruje. Polecenie CLI `nspguard` pokazuje stan.

## Przebudowa firmware

W kontenerze `ghcr.io/nabucasa/silabs-firmware-builder:latest` skopiuj repo buildera z dołożonymi `source/src/*` i `source/manifests/nspanel`:

```
python3 -m tools.build_project --manifest manifests/nspanel/nspanel_ot_ftd.yaml --output gbl --output-dir /tmp/a --build-dir /tmp/b
python tools/gbl_to_prog.py <wej.gbl> <wyj.gbl>
python tools/gblinfo.py <wyj.gbl>
```

Build wykonuj w systemie plików kontenera (na zamontowanym katalogu z Windows `slc` przekracza limit czasu).

## Bezpieczeństwo

ADB po sieci na panelu jest otwarty bez uwierzytelnienia (tak jest po instalacji narzędzia do roota, patrz wyżej). Rozważ wyłączenie go po zakończeniu pracy.

## Status zestawu

Kroki sondy, flashowania i dołączania do Thread są oparte na ręcznie przetestowanej procedurze. Sam `install.ps1`, który je automatyzuje,
**nie był jeszcze przetestowany od początku do końca na panelu**. Pierwsze uruchomienie traktuj ostrożnie i obserwuj wyniki każdego etapu.
