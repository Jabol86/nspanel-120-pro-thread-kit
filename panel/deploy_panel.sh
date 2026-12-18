#!/system/bin/sh
# Deploy the NSPanel sensors (light, proximity, status) on the panel. Run as root after pushing the files
# to /data/local/tmp:  su -c 'sh /data/local/tmp/deploy_panel.sh <name>'
# Files: light_mqtt.sh status_mqtt.sh filter.awk uart_parse.awk light.conf.<name> mqcred.tmp
N=$1
D=/data/local/nspanel_light
T=/data/local/tmp
[ -n "$N" ] || { echo "give the panel name (letters, digits, _)"; exit 1; }
[ "$(id -u)" = 0 ] || { echo "run as root"; exit 1; }

echo "== pre-flight check"
ok=1
for f in /vendor/bin/siliconlabs_host/mosquitto_pub /vendor/bin/siliconlabs_host/libmosquitto.so.1 /dev/ttyS5; do
  [ -e $f ] || { echo "MISSING $f"; ok=0; }
done
for a in awk stty timeout cut setsid; do busybox --list | grep -qx $a || { echo "MISSING busybox $a"; ok=0; }; done
which iw >/dev/null 2>&1 || { echo "MISSING iw"; ok=0; }
dumpsys sensorservice | grep -q '^Light sensor: last' || { echo "MISSING Light sensor block in dumpsys (no app holding the sensor?)"; ok=0; }
dumpsys sensorservice | grep -q '^Proximity sensor: last' || echo "note: no Proximity block (proximity will have no data)"
grep -q "disabled for OpenThread" /vendor/bin/siliconlabs_host/run.sh || { echo "run.sh is not the version produced by disable_sonoff_zstack.sh"; ok=0; }
[ -f $T/mqcred.tmp ] || { echo "MISSING $T/mqcred.tmp"; ok=0; }
[ $ok = 1 ] || { echo "CHECK FAILED - nothing was changed"; exit 1; }
echo "check ok"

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
echo "== processes"; ps -A -o PID,PPID,ARGS | grep -E 'nspanel_light' | grep -v grep | busybox cut -c1-100
echo "== light.log"; tail -3 $D/light.log
echo "== status.log"; tail -3 $D/status.log
