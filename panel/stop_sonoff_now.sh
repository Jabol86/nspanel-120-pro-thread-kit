#!/system/bin/sh
# Free the radio port on a panel that still runs the stock stack (until reboot only).
# Run as root: su -c 'sh /data/local/tmp/stop_sonoff_now.sh'
# Order matters: guard first (it respawns zgateway), then zgateway. mosquitto is left alone.
for p in /proc/[0-9]*; do
  c=$(cat $p/cmdline 2>/dev/null | tr '\0' ' ')
  case "$c" in
    *guard_process.sh*) echo "kill guard ${p#/proc/}"; kill ${p#/proc/} ;;
  esac
done
sleep 1
for p in /proc/[0-9]*; do
  c=$(cat $p/cmdline 2>/dev/null | tr '\0' ' ')
  case "$c" in
    */zgateway*) echo "kill zgateway ${p#/proc/}"; kill ${p#/proc/} ;;
  esac
done
sleep 3
echo "--- ttyS5 holders (should be empty):"
for p in /proc/[0-9]*; do ls -l $p/fd 2>/dev/null | grep -q ttyS5 && echo "${p#/proc/} $(cat $p/cmdline | tr '\0' ' ')"; done
echo "--- end"
