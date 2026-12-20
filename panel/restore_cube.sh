#!/system/bin/sh
# Undo disable_cube.sh: let the Termux Zigbee bridge start again (only useful with a Zigbee/EZSP firmware on the radio).
SV=/data/data/com.termux/files/usr/var/service/cube
rm -f $SV/down
[ -p $SV/supervise/control ] && timeout 3 sh -c "printf u > $SV/supervise/control"
echo "cube service enabled again"
