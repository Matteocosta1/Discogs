#!/bin/bash
# Fotografa le schermate su ogni simulatore (3 alla volta).
BID=it.vinylhustler.app
APP=$(find dd/Build/Products -maxdepth 2 -name "VinylHustler.app" -path "*iphonesimulator*" | head -1)
echo "App: $APP"
mkdir -p foto

runtime() {
  xcrun simctl list runtimes -j | python3 -c '
import json,sys
m=sys.argv[1]
import re
rs=[r for r in json.load(sys.stdin)["runtimes"] if re.search(r"SimRuntime\.iOS-[0-9]+-[0-9]+(-[0-9]+)?$", r["identifier"]) and r.get("isAvailable")]
if m!="max": rs=[r for r in rs if r["version"].split(".")[0]==m]
rs.sort(key=lambda r: tuple(int(x) for x in r["version"].split(".")))
print(rs[-1]["identifier"]+" "+rs[-1]["version"] if rs else "")' "$1"
}
modello() {
  xcrun simctl list devicetypes -j | python3 -c '
import json,sys
n=sys.argv[1]
ts=json.load(sys.stdin)["devicetypes"]
t=[d for d in ts if d["name"]==n] or [d for d in ts if d["name"].startswith(n)]
print(t[0]["identifier"]+"|"+t[0]["name"] if t else "")' "$1"
}

SCATTI=(
  "01-foto|-vetrinaSezione 0"
  "02-bozze|-vetrinaSezione 1"
  "03-inventario|-vetrinaSezione 2"
  "04-ordini|-vetrinaSezione 3"
  "05-cerca|-vetrinaSezione 4"
  "06-scheda|-vetrinaSezione 4 -vetrinaFoglio scheda"
  "07-versioni|-vetrinaSezione 4 -vetrinaFoglio versioni"
  "08-collection|-vetrinaSezione 7"
  "09-chat|-vetrinaSezione 5"
  "10-settings|-vetrinaSezione 6"
)

fai() {
  local major="$1" nome="$2"
  local r; r=$(runtime "$major")
  [ -z "$r" ] && { echo "SALTO $nome (iOS $major): simulatore iOS assente"; return; }
  local R="${r% *}" ver="${r#* }"
  local m; m=$(modello "$nome")
  [ -z "$m" ] && { echo "SALTO $nome: modello assente"; return; }
  local T="${m%%|*}" vero="${m#*|}"
  local U; U=$(xcrun simctl create "v-$vero-$ver" "$T" "$R" 2>&1) || { echo "SALTO $vero iOS $ver: $U"; return; }
  echo "== $vero · iOS $ver ($U)"
  local ok=0
  for t in 1 2 3; do
    xcrun simctl boot "$U" 2>/dev/null
    if xcrun simctl bootstatus "$U" -b > /dev/null 2>&1; then ok=1; break; fi
    echo "riprovo l'avvio di $vero ($t)"; sleep 15
  done
  [ $ok = 1 ] || { echo "SALTO $vero iOS $ver: non si avvia"; xcrun simctl delete "$U"; return; }
  xcrun simctl status_bar "$U" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 2>/dev/null || true
  local dir="foto/iOS $ver/$vero"
  mkdir -p "$dir"
  xcrun simctl install "$U" "$APP" > "$dir/installa.txt" 2>&1; echo "installazione: $?" >> "$dir/installa.txt"
  xcrun simctl listapps "$U" 2>/dev/null | grep -c vinylhustler >> "$dir/installa.txt"
  for p in camera microphone photos; do xcrun simctl privacy "$U" grant $p $BID 2>/dev/null || true; done
  # diagnosi: avvio senza vetrina, poi con vetrina e attesa lunga, più il registro dell'app
  xcrun simctl launch "$U" $BID > "$dir/avvio.txt" 2>&1; sleep 15
  xcrun simctl io "$U" screenshot "$dir/00-senza-vetrina.png" > /dev/null 2>&1
  xcrun simctl terminate "$U" $BID 2>/dev/null; sleep 1
  xcrun simctl launch "$U" $BID -vetrina -vetrinaSezione 6 >> "$dir/avvio.txt" 2>&1; sleep 25
  xcrun simctl io "$U" screenshot "$dir/00-attesa-lunga.png" > /dev/null 2>&1
  xcrun simctl spawn "$U" log show --last 2m --style compact --predicate 'process == "VinylHustler"' > "$dir/app-log.txt" 2>&1
  for f in "$dir"/00-*.png; do sips -Z 1400 -s format jpeg -s formatOptions 75 "$f" --out "${f%.png}.jpg" > /dev/null 2>&1 && rm -f "$f"; done
  for s in "${SCATTI[@]}"; do
    local n="${s%%|*}" a="${s#*|}"
    xcrun simctl terminate "$U" $BID 2>/dev/null
    sleep 1
    xcrun simctl launch "$U" $BID -vetrina $a > /dev/null
    case $n in 06*|07*) sleep 12 ;; *) sleep 9 ;; esac
    xcrun simctl io "$U" screenshot "$dir/$n.png" > /dev/null 2>&1
    sips -Z 1400 -s format jpeg -s formatOptions 75 "$dir/$n.png" --out "$dir/$n.jpg" > /dev/null 2>&1 && rm -f "$dir/$n.png"
  done
  local c; c=$(xcrun simctl get_app_container "$U" $BID data 2>/dev/null)
  [ -n "$c" ] && cp "$c/Documents/vetrina-log.txt" "$dir/rete.txt" 2>/dev/null
  ls ~/Library/Logs/DiagnosticReports/ 2>/dev/null | grep -i vinyl > "$dir/crash-elenco.txt"
  cp ~/Library/Logs/DiagnosticReports/VinylHustler* "$dir/" 2>/dev/null
  xcrun simctl shutdown "$U"
  xcrun simctl delete "$U"
  echo "fatto: $vero · iOS $ver"
}

corsia() { for d in "$@"; do fai "${d%%|*}" "${d#*|}"; done; }

# PIANO: una riga per simulatore, «versione|modello» (versione = 18, 26 o max)
c1=(); c2=(); c3=(); n=0
while IFS= read -r riga; do
  [ -z "$riga" ] && continue
  case $((n % 3)) in 0) c1+=("$riga") ;; 1) c2+=("$riga") ;; 2) c3+=("$riga") ;; esac
  n=$((n + 1))
done <<< "$PIANO"
xcrun simctl list runtimes
[ ${#c1[@]} -gt 0 ] && { corsia "${c1[@]}" > corsia1.log 2>&1 & }
sleep 20
[ ${#c2[@]} -gt 0 ] && { corsia "${c2[@]}" > corsia2.log 2>&1 & }
sleep 20
[ ${#c3[@]} -gt 0 ] && { corsia "${c3[@]}" > corsia3.log 2>&1 & }
wait
cat corsia*.log | tee foto/registro.txt
find foto -name "*.jpg" | wc -l
