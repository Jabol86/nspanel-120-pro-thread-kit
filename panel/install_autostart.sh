#!/system/bin/sh
# Autostart demona czujnika swiatla: dopisuje start do (juz wylaczonego) run.sh.
# Uruchom jako root:  su -c 'sh /data/local/tmp/install_autostart.sh'
# Cofniecie: usun /data/local/nspanel_light (run.sh startuje demona tylko, gdy ten plik istnieje)
#            albo uruchom ponownie disable_sonoff_zstack.sh.
V=/vendor/bin/siliconlabs_host
R=$V/run.sh

[ "$(id -u)" = "0" ] || { echo "run as root"; exit 1; }
grep -q "disabled for OpenThread" "$R" || { echo "run.sh nie jest wersja po disable_sonoff_zstack.sh - stop"; cat "$R"; exit 1; }
[ -f /data/local/nspanel_light/light_mqtt.sh ] || { echo "brak /data/local/nspanel_light/light_mqtt.sh"; exit 1; }

mount -o remount,rw /vendor 2>/dev/null || mount -o remount,rw /dev/block/by-name/vendor /vendor || { echo "cannot remount /vendor rw"; exit 1; }
cat > "$R" <<'EOF'
#!/bin/bash
# disabled for OpenThread: the radio no longer speaks Zigbee/EZSP, so the stock
# zgateway/guard/mosquitto stack is not started. Original: run.sh.nspanel-orig
echo "$(date +'%Y-%m-%d %H:%M:%S') Sonoff ZStack disabled (OpenThread radio)" > /vendor/run.log
# NSPanel light sensor -> MQTT (nspanel_light), started only if installed
if [ -f /data/local/nspanel_light/light_mqtt.sh ]; then
  sleep 20
  /system/bin/busybox setsid sh /data/local/nspanel_light/light_mqtt.sh > /dev/null 2>&1 < /dev/null &
fi
exit 0
EOF
sync
mount -o remount,ro /vendor
echo "zapisano:"; cat "$R"; ls -lZ "$R"; mount | grep ' /vendor '
