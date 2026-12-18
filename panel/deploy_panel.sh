#!/system/bin/sh
# Wdrozenie czujnikow NSPanel (swiatlo, zblizenie, status) na panel. Uruchom jako root po wgraniu plikow
# do /data/local/tmp:  su -c 'sh /data/local/tmp/deploy_panel.sh <nazwa>'
# Pliki: light_mqtt.sh status_mqtt.sh filter.awk uart_parse.awk light.conf.<nazwa> mqcred.tmp
N=$1
D=/data/local/nspanel_light
T=/data/local/tmp
[ -n "$N" ] || { echo "podaj nazwe panelu (litery, cyfry, _)"; exit 1; }
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }

echo "== kontrola wstepna"
ok=1
for f in /vendor/bin/siliconlabs_host/mosquitto_pub /vendor/bin/siliconlabs_host/libmosquitto.so.1 /dev/ttyS5; do
  [ -e $f ] || { echo "BRAK $f"; ok=0; }
done
for a in awk stty timeout cut setsid; do busybox --list | grep -qx $a || { echo "BRAK busybox $a"; ok=0; }; done
which iw >/dev/null 2>&1 || { echo "BRAK iw"; ok=0; }
dumpsys sensorservice | grep -q '^Light sensor: last' || { echo "BRAK bloku Light sensor w dumpsys (kiosk nie trzyma czujnika?)"; ok=0; }
dumpsys sensorservice | grep -q '^Proximity sensor: last' || echo "uwaga: brak bloku Proximity (zbliżenie bez danych)"
grep -q "disabled for OpenThread" /vendor/bin/siliconlabs_host/run.sh || { echo "run.sh nie jest wersja po disable_sonoff_zstack.sh"; ok=0; }
[ -f $T/mqcred.tmp ] || { echo "BRAK $T/mqcred.tmp"; ok=0; }
[ $ok = 1 ] || { echo "KONTROLA NIEUDANA - nic nie zmieniono"; exit 1; }
echo "kontrola ok"

mkdir -p $D/cfg
for f in light_mqtt.sh status_mqtt.sh; do cp $T/$f $D/$f; chmod 755 $D/$f; done
for f in filter.awk uart_parse.awk; do cp $T/$f $D/$f; chmod 600 $D/$f; done
cp $T/light.conf.$N $D/light.conf; chmod 600 $D/light.conf
cat $T/mqcred.tmp > $D/cfg/mosquitto_pub; chmod 600 $D/cfg/mosquitto_pub
chmod 700 $D $D/cfg
rm -f $T/light_mqtt.sh $T/status_mqtt.sh $T/filter.awk $T/uart_parse.awk $T/light.conf.* $T/mqcred.tmp $T/deploy_panel.sh

for p in $(ps -A -o PID,ARGS | grep -E 'nspanel_light/(light_mqtt\.sh|status_mqtt\.sh|filter\.awk)' | grep -v grep | busybox cut -c1-6); do kill -9 $p 2>/dev/null; done
sleep 2
busybox setsid sh $D/light_mqtt.sh > /dev/null 2>&1 < /dev/null &
sleep 25
echo "== procesy"; ps -A -o PID,PPID,ARGS | grep -E 'nspanel_light' | grep -v grep | busybox cut -c1-100
echo "== light.log"; tail -3 $D/light.log
echo "== status.log"; tail -3 $D/status.log
