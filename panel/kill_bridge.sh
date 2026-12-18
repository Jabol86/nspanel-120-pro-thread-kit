#!/system/bin/sh
# Konczy stary most UART->TCP (nc/cat na /dev/ttyS5), zeby nie kradl bajtow nowemu polaczeniu.
for p in /proc/[0-9]*; do
  c=$(cat $p/cmdline 2>/dev/null | tr '\0' ' ')
  case "$c" in
    *"nc -l -p 9999"*|*"cat /dev/ttyS5"*|*"cat > /dev/ttyS5"*|*"bridge.sh"*) kill ${p#/proc/} 2>/dev/null ;;
  esac
done
exit 0
