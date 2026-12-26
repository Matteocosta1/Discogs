SDK=$(xcrun --sdk iphonesimulator --show-sdk-path); mkdir -p foto
RT=$(xcrun simctl list runtimes -j | python3 -c "import json,sys;r=[x for x in json.load(sys.stdin)['runtimes'] if x['platform']=='iOS' and x['isAvailable'] and x['version'].startswith('18')];print(r[-1]['identifier'])")
for v in nuova vecchia; do
  F=""; [ $v = nuova ] && F="-D NUOVA"
  mkdir -p $v.app; cp prova/Info.plist prova/copertine/*.png $v.app/
  xcrun swiftc $F -sdk "$SDK" -target arm64-apple-ios18.0-simulator -swift-version 5 -O -parse-as-library prova/contorno.swift prova/foto.swift prova/ImmagineRete.swift prova/$v/*.swift -o $v.app/Banco 2>&1 | tee -a foto/compila.txt | grep -E "error|warning"
  [ -f $v.app/Banco ] || { echo "$v NON COMPILA"; [ $v = nuova ] && exit 1; }
done
ID=$(xcrun simctl create banco "iPhone 15 Pro" "$RT"); xcrun simctl boot $ID; xcrun simctl bootstatus $ID -b >/dev/null
for v in nuova vecchia; do
  codesign -s - -f $v.app; xcrun simctl install $ID $v.app; rm -f /tmp/prova.log /tmp/prova.ok
  xcrun simctl launch --terminate-running-process $ID it.prova.ruota; fatte=0; PV=
  for i in $(seq 1 900); do
    n=$(grep -cE "^(FOTO|VIDEO|STOP)" /tmp/prova.log 2>/dev/null); n=${n:-0}
    if [ "$n" -gt "$fatte" ]; then
      fatte=$n; r=$(grep -E "^(FOTO|VIDEO|STOP)" /tmp/prova.log | tail -1)
      case "$r" in
        VIDEO) xcrun simctl io $ID recordVideo --codec=h264 -f foto/$v.mp4 >/dev/null 2>&1 & PV=$!; sleep 3;;
        STOP) kill -INT $PV; wait $PV;;
        *) xcrun simctl io $ID screenshot --type=png foto/$v-${r#FOTO }.png >/dev/null 2>&1;;
      esac
      touch /tmp/prova.ok
    fi
    grep -q FINITO /tmp/prova.log 2>/dev/null && break; sleep 0.2
  done
  sed "s/^/$v: /" /tmp/prova.log | tee -a foto/registro.txt
done
git config user.name banco; git config user.email banco@example.invalid
git checkout -q --orphan prova-foto; git rm -rq --cached . ; git add -f foto; git commit -qm "foto della prova"; git push -qf origin prova-foto
