#!/system/bin/sh
# Disable the stock Sonoff Zigbee gateway stack (zgateway + guard + mosquitto) on an
# NSPanel Pro whose radio now runs OpenThread. Run as root on the panel:
#   su -c 'sh /data/local/tmp/disable_sonoff_zstack.sh'
#
# What it does: the factory boot script /system/bin/rootsudaemon.sh (NOT touched, it also
# sets up audio, relays and su) ends with "sh /vendor/bin/siliconlabs_host/run.sh &".
# We keep a backup of that small run.sh and replace it with a script that does nothing.
# Undo with restore_sonoff_zstack.sh.
V=/vendor/bin/siliconlabs_host
R=$V/run.sh
B=$V/run.sh.nspanel-orig

[ "$(id -u)" = "0" ] || { echo "run as root"; exit 1; }
[ -f "$R" ] || { echo "no $R - not an NSPanel Pro stack?"; exit 1; }

if ! grep -q run_guard_process "$R" && [ ! -f "$B" ]; then
  echo "run.sh looks unfamiliar, refusing to touch it:"; cat "$R"; exit 1
fi

mount -o remount,rw /vendor 2>/dev/null || mount -o remount,rw /dev/block/by-name/vendor /vendor || { echo "cannot remount /vendor rw"; exit 1; }

[ -f "$B" ] || cp -p "$R" "$B" || { echo "backup failed"; mount -o remount,ro /vendor; exit 1; }
cmp -s "$R" "$B" || grep -q "disabled for OpenThread" "$R" || { echo "backup differs from run.sh, stop"; mount -o remount,ro /vendor; exit 1; }

# overwrite in place so owner, mode and SELinux label stay the same
cat > "$R" <<'EOF'
#!/bin/bash
# disabled for OpenThread: the radio no longer speaks Zigbee/EZSP, so the stock
# zgateway/guard/mosquitto stack is not started. Original: run.sh.nspanel-orig
echo "$(date +'%Y-%m-%d %H:%M:%S') Sonoff ZStack disabled (OpenThread radio)" > /vendor/run.log
exit 0
EOF

sync
mount -o remount,ro /vendor
echo "done. backup: $B"
echo "now stopping the running pieces (until reboot they were running from old run.sh):"
for n in guard_process.sh; do for p in $(ps -A -o PID,ARGS | grep "$n" | grep -v grep | while read a b; do echo $a; done); do kill $p; done; done
sleep 1
killall zgateway mosquitto 2>/dev/null
ps -A | grep -E 'zgateway|mosquitto|guard' | grep -v grep || echo "all stopped"
