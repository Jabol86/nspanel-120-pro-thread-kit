#!/system/bin/sh
# NSPanel Pro 120 variant: keep the Termux Zigbee bridge (runit service "cube") from starting at boot,
# because the radio now runs OpenThread. Undo: panel/restore_cube.sh
SV=/data/data/com.termux/files/usr/var/service/cube
[ -d $SV ] || { echo "no cube service at $SV - nothing to disable"; exit 0; }
touch $SV/down && chown $(stat -c %u:%g $SV) $SV/down && echo "cube service disabled at boot ($SV/down)"
