#!/system/bin/sh
# Autostart for the light-sensor daemon: adds the start-up to the (already disabled) run.sh.
# Run as root:  su -c 'sh /data/local/tmp/install_autostart.sh'
# Undo: delete /data/local/nspanel_light (run.sh starts the daemon only if that file exists)
#       or run disable_sonoff_zstack.sh again.
V=/vendor/bin/siliconlabs_host
R=$V/run.sh

[ "$(id -u)" = "0" ] || { echo "run as root"; exit 1; }
grep -q "disabled for OpenThread" "$R" || { echo "run.sh is not the version produced by disable_sonoff_zstack.sh - stop"; cat "$R"; exit 1; }
[ -f /data/local/nspanel_light/light_mqtt.sh ] || { echo "missing /data/local/nspanel_light/light_mqtt.sh"; exit 1; }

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
echo "written:"; cat "$R"; ls -lZ "$R"; mount | grep ' /vendor '
