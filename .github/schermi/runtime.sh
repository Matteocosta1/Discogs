#!/bin/bash
# Se mancano, scarica i simulatori di iOS 18 e iOS 26.
ce() {
  xcrun simctl list runtimes -j | python3 -c '
import json,sys,re
m=sys.argv[1]
print(any(re.search(r"SimRuntime\.iOS-[0-9]+-[0-9]+(-[0-9]+)?$", r["identifier"]) and r.get("isAvailable") and r["version"].split(".")[0]==m for r in json.load(sys.stdin)["runtimes"]))' "$1"
}
echo "== Xcode installati"; ls -d /Applications/Xcode* 2>/dev/null
scarica() {   # $1 = versione, $2 = Xcode da usare (vuoto = quello attivo)
  if [ -n "$2" ]; then DEVELOPER_DIR="$2/Contents/Developer" xcodebuild -downloadPlatform iOS -buildVersion "$1"
  else xcodebuild -downloadPlatform iOS -buildVersion "$1"; fi
}
for major in 26 18; do
  if [ "$(ce $major)" = "True" ]; then echo "iOS $major presente"; continue; fi
  case $major in
    18) versioni="18.6 18.5 18.4" ;;
    26) versioni="26.4 26.3 26.2" ;;
  esac
  fatto=0
  for x in "" $(ls -d /Applications/Xcode_26* /Applications/Xcode_16* 2>/dev/null | sort -r); do
    for v in $versioni; do
      echo "== scarico iOS $v con ${x:-Xcode attivo}"
      if scarica "$v" "$x"; then echo "iOS $v installato"; fatto=1; break 2; fi
    done
  done
  if [ $fatto = 0 ] && command -v xcodes > /dev/null; then
    for v in $versioni; do echo "== xcodes iOS $v"; xcodes runtimes install "iOS $v" && { echo "iOS $v installato (xcodes)"; break; }; done
  fi
done
