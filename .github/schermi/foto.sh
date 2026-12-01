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
  xcrun simctl install "$U" "$APP"
  for p in camera microphone photos; do xcrun simctl privacy "$U" grant $p $BID 2>/dev/null || true; done
  local dir="foto/iOS $ver/$vero"
  mkdir -p "$dir"
  # primo avvio a vuoto (il primo è sempre più lento)
  xcrun simctl launch "$U" $BID -vetrina -vetrinaSezione 6 > /dev/null; sleep 12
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
  xcrun simctl shutdown "$U"
  xcrun simctl delete "$U"
  echo "fatto: $vero · iOS $ver"
}

corsia() { for d in "$@"; do fai "${d%%|*}" "${d#*|}"; done; }

# dopo gli scaricamenti il servizio dei simulatori si riavvia pulito
xcrun simctl shutdown all 2>/dev/null
killall -9 com.apple.CoreSimulator.CoreSimulatorService 2>/dev/null
sleep 10
xcrun simctl list runtimes
corsia "26|iPhone 13 mini" "26|iPad Air 11-inch" "max|iPhone 17" "18|iPhone 16 Pro Max" > corsia1.log 2>&1 &
sleep 20
corsia "26|iPhone 14" "26|iPhone 16 Pro Max" "18|iPhone SE (3rd generation)" "max|iPhone 17 Pro Max" > corsia2.log 2>&1 &
sleep 20
corsia "26|iPhone 17 Pro" "18|iPhone 13 mini" "18|iPhone 15 Pro" > corsia3.log 2>&1 &
wait
cat corsia1.log corsia2.log corsia3.log | tee foto/registro.txt
find foto -name "*.jpg" | wc -l
