#!/system/bin/sh
# NSPanel: Thread radio, Wi-Fi and system status -> MQTT (rarely, with hysteresis, does not flood the recorder).
# Design: every STATUS_PERIOD s we collect data, but publish only changes above a threshold
# or a "heartbeat" every STATUS_HB s (HA records only state changes, so the database does not grow).
# While the file $D/no_uart exists we do not touch /dev/ttyS5 (flashing, tools).
# STATUS_ONCE=1 - a single collection without publishing (test).
D=/data/local/nspanel_light
. $D/light.conf
export LD_LIBRARY_PATH=/vendor/bin/siliconlabs_host
export XDG_CONFIG_HOME=$D/cfg
PUB=/vendor/bin/siliconlabs_host/mosquitto_pub
BB=/system/bin/busybox
BASE=nspanel/$NAME
LOG=$D/status.log
PERIOD=${STATUS_PERIOD:-60}
SHB=${STATUS_HB:-1800}
TTY=/dev/ttyS5
RAW=$D/uart.raw
ONCE=${STATUS_ONCE:-0}

if [ "$ONCE" != 1 ]; then
  for p in $(ps -A -o PID,ARGS | grep -E 'nspanel_light/status_mqtt\.sh' | grep -v grep | $BB cut -c1-6); do
    [ "$p" != "$$" ] && kill -9 $p 2>/dev/null
  done
  sleep 1
  echo $$ > $D/status.pid
fi

pubmsg() {  # topic payload [options...]
  [ "$ONCE" = 1 ] && { echo "PUB $1 = $2"; return 0; }
  t=$1; m=$2; shift 2
  i=0
  until $BB timeout -t 10 $PUB -q 1 "$@" -t "$t" -m "$m" >>$LOG 2>&1; do
    i=$((i+1)); [ $i -ge 3 ] && { echo "$(date +%T) publish failed: $t" >>$LOG; return 1; }
    sleep 3
  done
}

# disc <component> <key> <name> [extra JSON fields starting with a comma]
disc() {
  ex=$((SHB*4))
  dev="\"device\":{\"identifiers\":[\"nspanel_$NAME\"],\"name\":\"NSPanel $LABEL\",\"manufacturer\":\"Sonoff\",\"model\":\"NSPanel Pro\"}"
  cfg="{\"name\":\"$3\",\"unique_id\":\"nspanel_${NAME}_$2\",\"default_entity_id\":\"$1.nspanel_${NAME}_$2\",\"state_topic\":\"$BASE/$2\",\"entity_category\":\"diagnostic\",\"expire_after\":$ex$4,$dev}"
  pubmsg homeassistant/$1/nspanel_${NAME}_$2/config "$cfg" -r
}

discovery() {
  disc sensor thread_role "Thread: role" ',"device_class":"enum","options":["disabled","detached","child","router","leader"]' || return 1
  disc sensor thread_neighbors "Thread: neighbors" ',"state_class":"measurement","icon":"mdi:router-network"'
  disc sensor thread_children "Thread: attached children" ',"state_class":"measurement","icon":"mdi:devices"'
  disc sensor thread_best_rssi "Thread: best signal" ',"device_class":"signal_strength","unit_of_measurement":"dBm","state_class":"measurement"'
  disc sensor thread_ip_fail "Thread: failed sends" ',"unit_of_measurement":"%","state_class":"measurement","icon":"mdi:package-variant-closed-remove"'
  disc sensor radio_reset "Radio: last reset" ',"icon":"mdi:restart-alert"'
  disc sensor radio_guard "Radio: guard failures" ',"state_class":"measurement","icon":"mdi:shield-alert"'
  disc sensor radio_fw "Radio: firmware" ',"icon":"mdi:chip"'
  disc sensor wifi_rssi "Wi-Fi: signal" ',"device_class":"signal_strength","unit_of_measurement":"dBm","state_class":"measurement"'
  disc sensor wifi_ap "Wi-Fi: access point" ',"icon":"mdi:access-point"'
  disc sensor wifi_freq "Wi-Fi: frequency" ',"device_class":"frequency","unit_of_measurement":"MHz"'
  disc sensor sys_boot "Last restart" ',"device_class":"timestamp"'
  disc sensor sys_load "Load 5 min" ',"state_class":"measurement","icon":"mdi:gauge"'
  disc sensor sys_swap "Swap used" ',"device_class":"data_size","unit_of_measurement":"MB","state_class":"measurement"'
}

now() { date +%s; }

# emit <key> <value> <threshold>   threshold=0 -> text/discrete (publish when different), >0 -> number (publish when the change >= threshold)
emit() {
  k=$1; v=$2; thr=$3
  [ -n "$v" ] || return 0
  eval "lv=\$LV_$k; lt=\$LT_$k"
  n=$(now)
  send=0
  if [ -z "$lt" ]; then send=1
  elif [ $((n - lt)) -ge $SHB ]; then send=1
  elif [ "$thr" = 0 ]; then [ "$v" != "$lv" ] && send=1
  else $BB awk -v a="$v" -v b="$lv" -v t="$thr" 'BEGIN{d=a-b; if(d<0)d=-d; exit !(d>=t)}' && send=1
  fi
  if [ $send = 1 ]; then
    if pubmsg $BASE/$k "$v" -r; then eval "LV_$k=\"\$v\"; LT_$k=$n"; fi
  fi
}

collect_thread() {
  [ -e $D/no_uart ] && return 0
  [ -c $TTY ] || return 0
  $BB stty -F $TTY 115200 raw -echo 2>/dev/null
  : > $RAW
  cat $TTY > $RAW 2>/dev/null &
  rp=$!
  sleep 1
  { printf '\r\n'; sleep 0.3
    for c in state rloc16 'neighbor table' 'child table' 'counters ip' nspguard $1; do
      printf '%s\r\n' "$c"; sleep 0.6
    done; } > $TTY 2>/dev/null
  sleep 1
  kill $rp 2>/dev/null; wait $rp 2>/dev/null
  $BB awk -f $D/uart_parse.awk $RAW > $D/uart.out 2>/dev/null
  while read k v; do
    case $k in
      role) emit thread_role "$v" 0 ;;
      neighbors) emit thread_neighbors "$v" 1 ;;
      children) emit thread_children "$v" 1 ;;
      best) emit thread_best_rssi "$v" 4 ;;
      ipfail) emit thread_ip_fail "$v" 1 ;;
      reset) emit radio_reset "$v" 0 ;;
      guard) emit radio_guard "$v" 1 ;;
      fw) emit radio_fw "$v" 0 ;;
    esac
  done < $D/uart.out
  [ "$ONCE" = 1 ] && { echo "--- uart.out"; cat $D/uart.out; }
}

collect_wifi() {
  l=$(iw dev wlan0 link 2>/dev/null)
  case "$l" in *Connected*) ;; *) return 0 ;; esac
  rssi=$(echo "$l" | $BB awk '/signal:/{print $2}')
  ap=$(echo "$l" | $BB awk '/Connected to/{print $3}')
  fr=$(echo "$l" | $BB awk '/freq:/{print $2}')
  emit wifi_rssi "$rssi" 5
  emit wifi_ap "$ap" 0
  emit wifi_freq "$fr" 1
}

collect_sys() {
  up=$($BB awk '{printf "%d", $1}' /proc/uptime)
  boot=$(( $(now) - up ))
  # round to 5 min and publish only after a real reboot (clock/NTP error does not cause changes)
  boot=$(( (boot + 150) / 300 * 300 ))
  iso=$($BB awk -v e=$boot 'BEGIN{z=int(e/86400)+719468; era=int(z/146097); doe=z-era*146097;
    yoe=int((doe-int(doe/1460)+int(doe/36524)-int(doe/146096))/365); y=yoe+era*400;
    doy=doe-(365*yoe+int(yoe/4)-int(yoe/100)); mp=int((5*doy+2)/153); d=doy-int((153*mp+2)/5)+1;
    m=(mp<10)?mp+3:mp-9; if(m<=2)y++; s=e%86400;
    printf "%04d-%02d-%02dT%02d:%02d:%02d+00:00", y,m,d,int(s/3600),int((s%3600)/60),s%60}')
  emit sys_boot "$iso" 0
  emit sys_load "$($BB awk '{print $2}' /proc/loadavg)" 0.5
  emit sys_swap "$($BB awk '/SwapTotal/{t=$2} /SwapFree/{f=$2} END{printf "%d", (t-f)/1024}' /proc/meminfo)" 50
}

[ "$ONCE" = 1 ] || { n=0; until discovery; do n=$((n+1)); sleep 10; [ $n -ge 30 ] && break; done; }
echo "$(date +%T) start status $NAME period=${PERIOD}s hb=${SHB}s" >>$LOG

cycle=0
while :; do
  fwq=""; [ $((cycle % 60)) = 0 ] && fwq=version    # ask for the firmware version about once an hour
  collect_thread $fwq
  collect_wifi
  collect_sys
  [ "$ONCE" = 1 ] && exit 0
  cycle=$((cycle+1))
  [ "$(wc -c <$LOG)" -gt 200000 ] && tail -c 50000 $LOG >$LOG.n && mv $LOG.n $LOG
  sleep $PERIOD
done
