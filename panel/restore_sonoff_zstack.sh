#!/system/bin/sh
# Undo disable_sonoff_zstack.sh: put the original run.sh back. Run as root on the panel.
V=/vendor/bin/siliconlabs_host
R=$V/run.sh
B=$V/run.sh.nspanel-orig
[ "$(id -u)" = "0" ] || { echo "run as root"; exit 1; }
[ -f "$B" ] || { echo "no backup $B"; exit 1; }
mount -o remount,rw /vendor 2>/dev/null || mount -o remount,rw /dev/block/by-name/vendor /vendor || { echo "cannot remount /vendor rw"; exit 1; }
cat "$B" > "$R" && sync
mount -o remount,ro /vendor
echo "restored; the stack starts again at the next reboot (or: sh $R &)"
