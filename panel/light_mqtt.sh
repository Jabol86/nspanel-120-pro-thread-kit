#!/system/bin/sh
# NSPanel: light and proximity sensor -> MQTT (threshold filtering on the panel).
# Config: /data/local/nspanel_light/light.conf, credentials: .../cfg/mosquitto_pub
D=/data/local/nspanel_light
. $D/light.conf
export LD_LIBRARY_PATH=/vendor/bin/siliconlabs_host
export XDG_CONFIG_HOME=$D/cfg           # mosquitto_pub reads host/user/password here (not on the command line)
PUB=/vendor/bin/siliconlabs_host/mosquitto_pub
BB=/system/bin/busybox
TOPIC=nspanel/$NAME/illuminance
PTOPIC=nspanel/$NAME/proximity
LOG=$D/light.log
POLL_IDLE=${POLL_IDLE:-2}
BOOST=${BOOST:-10}
PRX_REL=${PRX_REL:-0.15}; PRX_MIN=${PRX_MIN:-10}; PRX_GAP=${PRX_GAP:-2}

# single instance
for p in $(ps -A -o PID,ARGS | grep -E 'nspanel_light/(light_mqtt\.sh|filter\.awk)' | grep -v grep | $BB cut -c1-6); do
  [ "$p" != "$$" ] && kill -9 $p 2>/dev/null
done
sleep 1
echo $$ > $D/pid

pubmsg() {  # topic payload [options...]
  t=$1; m=$2; shift 2
  i=0
  until $BB timeout -t 10 $PUB -q 1 "$@" -t "$t" -m "$m" >>$LOG 2>&1; do
    i=$((i+1)); [ $i -ge 3 ] && { echo "$(date +%T) publish failed: $t" >>$LOG; return 1; }
    sleep 3
  done
}

discovery() {
  dev='"device":{"identifiers":["nspanel_'$NAME'"],"name":"NSPanel '$LABEL'","manufacturer":"Sonoff","model":"NSPanel Pro"}'
  cfg='{"name":"Light sensor","unique_id":"nspanel_'$NAME'_illuminance","default_entity_id":"sensor.nspanel_'$NAME'_illuminance","device_class":"illuminance","unit_of_measurement":"lx","state_class":"measurement","state_topic":"'$TOPIC'","expire_after":'$((HB*3))','$dev'}'
  pubmsg homeassistant/sensor/nspanel_${NAME}_illuminance/config "$cfg" -r || return 1
  # proximity as a raw value (for numeric_state automations); an old binary entity, if any, is removed
  cfg='{"name":"Proximity","unique_id":"nspanel_'$NAME'_proximity_raw","default_entity_id":"sensor.nspanel_'$NAME'_proximity","state_topic":"'$PTOPIC'","state_class":"measurement","icon":"mdi:signal-distance-variant","expire_after":'$((HB*3))','$dev'}'
  pubmsg homeassistant/sensor/nspanel_${NAME}_proximity_raw/config "$cfg" -r || return 1
  pubmsg homeassistant/binary_sensor/nspanel_${NAME}_proximity/config "" -r
}

# wait for the network/broker after boot
n=0; until discovery; do n=$((n+1)); sleep 10; [ $n -ge 30 ] && break; done
echo "$(date +%T) start $NAME poll=${POLL_IDLE}s prx=$PRX_REL/$PRX_MIN/${PRX_GAP}s" >>$LOG

# the second daemon (Thread/Wi-Fi/system status) starts together with this one, if installed
if [ -f $D/status_mqtt.sh ]; then
  $BB setsid sh $D/status_mqtt.sh > /dev/null 2>&1 < /dev/null &
fi

# Poll dumpsys every POLL_IDLE s, and every 1 s for BOOST cycles after each publication
{
  boost=0
  while :; do
    dumpsys sensorservice
    echo "@@TICK $(date '+%s %T')"
    if [ -f $D/fast ]; then rm -f $D/fast; boost=$BOOST; fi
    if [ $boost -gt 0 ]; then boost=$((boost-1)); sleep 1; else sleep $POLL_IDLE; fi
  done
} | $BB awk -v REL=$REL -v MINLX=$MINLX -v JUMP=$JUMP -v HB=$HB -v SETTLE_PCT=$SETTLE_PCT -v MINGAP=${MINGAP:-2} \
      -v PRX_REL=$PRX_REL -v PRX_MIN=$PRX_MIN -v PRX_GAP=$PRX_GAP -f $D/filter.awk \
 | while read a b c; do
     case $a in
       PUB) pubmsg $TOPIC $b; : > $D/fast ;;
       PRX) pubmsg $PTOPIC $b; : > $D/fast ;;
       LOG) echo "$(date +%T) $b" >>$LOG ;;
     esac
     [ "$(wc -c <$LOG)" -gt 200000 ] && tail -c 50000 $LOG >$LOG.n && mv $LOG.n $LOG
   done
