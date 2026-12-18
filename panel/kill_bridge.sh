#!/system/bin/sh
# Stops an old UART->TCP bridge (nc/cat on /dev/ttyS5) so it does not steal bytes from a new connection.
for p in /proc/[0-9]*; do
  c=$(cat $p/cmdline 2>/dev/null | tr '\0' ' ')
  case "$c" in
    *"nc -l -p 9999"*|*"cat /dev/ttyS5"*|*"cat > /dev/ttyS5"*|*"bridge.sh"*) kill ${p#/proc/} 2>/dev/null ;;
  esac
done
exit 0
