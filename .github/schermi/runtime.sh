#!/bin/bash
# Se mancano, scarica i simulatori di iOS 18 e iOS 26.
ce() {
  xcrun simctl list runtimes -j | python3 -c '
import json,sys
m=sys.argv[1]
print(any("iOS" in r["identifier"] and r.get("isAvailable") and r["version"].split(".")[0]==m for r in json.load(sys.stdin)["runtimes"]))' "$1"
}
for major in 18 26; do
  if [ "$(ce $major)" = "True" ]; then echo "iOS $major presente"; continue; fi
  case $major in
    18) versioni="18.6 18.5 18.4 18.3.1 18.2" ;;
    26) versioni="26.4 26.3 26.2 26.1 26.0" ;;
  esac
  for v in $versioni; do
    echo "== scarico iOS $v"
    if xcodebuild -downloadPlatform iOS -buildVersion "$v"; then echo "iOS $v installato"; break; fi
  done
done
