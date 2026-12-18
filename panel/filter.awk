# NSPanel sensor filter: light (lx) and proximity (raw) from a single dumpsys reading.
# Input: the output of `dumpsys sensorservice` + lines "@@TICK <epoch> <HH:MM:SS>" (every 1-2 s).
# Output: "PUB <lux> <reason>", "PRX <value> <reason>", "LOG <text>".
# Parameters (-v): REL MINLX JUMP HB SETTLE_PCT MINGAP  and  PRX_REL PRX_MIN PRX_GAP

function abs(x) { return x < 0 ? -x : x }
function med3(a, b, c) {
  if ((a >= b && a <= c) || (a <= b && a >= c)) return a
  if ((b >= a && b <= c) || (b <= a && b >= c)) return b
  return c
}
function pub(m, why) {
  last = int(m + 0.5); lastt = epoch; havelast = 1
  print "PUB " last " " why
  fflush()
}
function ppub(v, why) {
  pl = v; plt = epoch; pinit = 1
  print "PRX " v " " why
  fflush()
}
# Proximity: raw ABS_DISTANCE value (latest event). Publish only a real change:
# >= max(PRX_MIN, PRX_REL * last), not more often than every PRX_GAP s; plus a heartbeat every HB s.
function prox(    v, d, thr) {
  if (pn == 0) return
  v = pnew
  if (!pinit) { ppub(v, "start"); return }
  d = abs(v - pl); thr = PRX_REL * pl; if (thr < PRX_MIN) thr = PRX_MIN
  if (d >= thr && epoch - plt >= PRX_GAP) { ppub(v, "change"); return }
  if (epoch - plt >= HB) ppub(v, "heartbeat")
}
function light(    m, age, diff, thr, big) {
  if (n == 0) return
  age = (nowd - wall + 86400) % 86400
  if (age > 30) {                       # no app is reading the sensor any more - data is stale
    if (!stale) { stale = 1; print "LOG stale-sensor"; fflush() }
    return
  }
  if (stale) { stale = 0; print "LOG sensor-back"; fflush() }
  m = (n >= 3) ? med3(vals[n-2], vals[n-1], vals[n]) : vals[n]
  if (m < 0) m = 0
  if (!havelast) { pub(m, "start"); return }
  diff = abs(m - last)
  thr = REL * last; if (thr < MINLX) thr = MINLX
  if (diff >= thr) {
    # not more often than every MINGAP s; the latest value is sent on the next eligible tick anyway
    if (epoch - lastt < MINGAP) return
    big = (diff >= JUMP * (last > 10 ? last : 10))
    # sudden drop to almost zero (sensor covered) - wait 1 tick for confirmation
    if (big && m < 0.1 * last && !confirm) { confirm = 1; return }
    confirm = 0
    pub(m, big ? "jump" : "change")
    settle = big ? epoch + 3 : 0
    return
  }
  confirm = 0
  if (settle && epoch >= settle) {      # after a big jump - send the settled value
    settle = 0
    if (abs(m - last) >= 1 && abs(m - last) >= SETTLE_PCT * last) { pub(m, "settle"); return }
  }
  if (epoch - lastt >= HB) pub(m, "heartbeat")
}

/^Light sensor: last/ { blk = "L"; n = 0; next }
/^Proximity sensor: last/ { blk = "P"; pn = 0; pmax = -1; next }
blk != "" && /wall=/ {
  s = $0; sub(/.*wall=/, "", s)
  split(substr(s, 1, 8), h, ":"); w = h[1] * 3600 + h[2] * 60 + h[3]
  v = s; sub(/^[^)]*\) */, "", v); sub(/,.*/, "", v); v = v + 0
  if (blk == "L") { vals[++n] = v; wall = w }
  else { pn++; pnew = v; if (v > pmax) pmax = v }
  next
}
blk != "" && !/wall=/ { blk = "" }
/^@@TICK/ {
  epoch = $2 + 0
  split($3, t, ":"); nowd = t[1] * 3600 + t[2] * 60 + t[3]
  prox()
  light()
}
