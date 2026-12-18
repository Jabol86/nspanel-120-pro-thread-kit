# Parser odpowiedzi CLI OpenThread zebranych z /dev/ttyS5.
# Wyjscie: linie "klucz wartosc" (tylko to, co udalo sie odczytac).
function trim(s) { gsub(/\r/, "", s); sub(/^> */, "", s); gsub(/^ +| +$/, "", s); return s }
{
  l = trim($0)
  if (l == "state" || l == "rloc16" || l == "neighbor table" || l == "child table" || \
      l == "counters ip" || l == "nspguard" || l == "version") { sec = l; got[sec]++; next }
  if (l == "" || l == "Done") next
  if (sec == "state" && l ~ /^(disabled|detached|child|router|leader)$/ && !s1) { print "role", l; s1 = 1 }
  else if (sec == "rloc16" && l ~ /^[0-9a-f][0-9a-f][0-9a-f][0-9a-f]$/ && !s2) { print "rloc", l; s2 = 1 }
  else if (sec == "neighbor table" && l ~ /^\|.*0x/) {
    split(l, f, "|"); r = f[5] + 0; nb++; if (nbn == 0 || r > best) best = r; nbn++
  }
  else if (sec == "child table" && l ~ /^\|.*0x/) ch++
  else if (sec == "counters ip" && l ~ /^TxSuccess:/) { split(l, f, ":"); txs = f[2] + 0 }
  else if (sec == "counters ip" && l ~ /^TxFailed:/) { split(l, f, ":"); txf = f[2] + 0; hasf = 1 }
  else if (sec == "nspguard" && l ~ /^reset 0x/) {
    split(l, f, " "); print "reset", f[2]
    for (i = 1; i in f; i++) if (f[i] ~ /^failures=/) { split(f[i], g, /[=\/]/); print "guard", g[2] }
  }
  else if (sec == "version" && l ~ /^SL-OPENTHREAD/ && !s3) { print "fw", l; s3 = 1 }
}
END {
  if (got["neighbor table"]) { print "neighbors", nb + 0; if (nbn > 0) print "best", best }
  if (got["child table"]) print "children", ch + 0
  if (hasf && txs + txf > 0) printf "ipfail %.1f\n", 100 * txf / (txs + txf)
  else if (hasf) print "ipfail 0.0"
}
