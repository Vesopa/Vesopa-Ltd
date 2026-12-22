#!/bin/bash
# As a member does it: each card's address opened in Safari on an iPhone
# simulator, with a picture and Wallet's own log for each.
#     simulator.sh <urls.txt> <out-folder>
urls=$1; out=$2; mkdir -p "$out"
id=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
r = sorted((k, v["udid"], v["name"]) for k, l in d.items() if "iOS" in k for v in l if v["name"].startswith("iPhone"))
print(r[-1][1]); print("simulator:", r[-1][0].split(".")[-1], r[-1][2], file=sys.stderr)')
xcrun simctl boot "$id"; xcrun simctl bootstatus "$id" > /dev/null
xcrun simctl openurl "$id" "https://backoffice.vesopaepos.com/health" || true
sleep 25
grep -v '^#' "$urls" | while read -r u; do
  [ -n "$u" ] || continue
  n=$(basename "$u" .pkpass); s=$(date '+%Y-%m-%d %H:%M:%S')
  echo "=== $n"
  curl -sI "$u" | tr -d '\r' | grep -i -E '^HTTP|content-type'
  xcrun simctl openurl "$id" "$u" || true
  sleep 22
  xcrun simctl io "$id" screenshot "$out/$n.png" > /dev/null 2>&1
  xcrun simctl spawn "$id" log show --start "$s" --style compact \
    --predicate 'subsystem CONTAINS[c] "passkit" OR process == "passd"' > "$out/$n.log" 2>/dev/null || true
  grep -i -E "Verifying (structure|signature)|Signature validation|Invalid data|enhanced|PKPassKitErrorDomain Code=1" "$out/$n.log" \
    | cut -c1-420 | head -12 || true
  xcrun simctl terminate "$id" com.apple.mobilesafari > /dev/null 2>&1 || true
  sleep 2
done
