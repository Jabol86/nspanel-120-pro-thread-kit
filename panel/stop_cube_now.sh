#!/system/bin/sh
# NSPanel Pro 120 variant: free the radio port held by the Termux Zigbee bridge (bridge-cube, ember adapter).
# Until reboot only: the runit service "cube" is told to go down, leftovers are killed.
# Run as root: su -c 'sh /data/local/tmp/stop_cube_now.sh'
SV=/data/data/com.termux/files/usr/var/service/cube
if [ -p $SV/supervise/control ]; then
  echo "runit: cube -> down"
  timeout 3 sh -c "printf d > $SV/supervise/control"
fi
sleep 4
for p in /proc/[0-9]*; do
  c=$(cat $p/cmdline 2>/dev/null | tr '\0' ' ')
  case "$c" in
    *pm2-runtime*|*bridge-cube*) echo "kill ${p#/proc/} $c"; kill ${p#/proc/} ;;
  esac
done
sleep 3
echo "--- ttyS5 holders (should be empty):"
for p in /proc/[0-9]*; do ls -l $p/fd 2>/dev/null | grep -q ttyS5 && echo "${p#/proc/} $(cat $p/cmdline | tr '\0' ' ')"; done
echo "--- end"
