#!/bin/bash
# run.sh <links.txt> <out>. links.txt, one "name value" a line: control (a
# PassKit test member's page), ours (our lock link), card (our locked card).
# With NAME set: only the card on the line of that name.
here=$(cd "$(dirname "$0")" && pwd); links=$1; out=$2; mkdir -p "$out" /tmp/web; chmod 777 "$out"
get() { awk -v k="$1" '$1==k{print $2}' "$links"; }
ua='Mozilla/5.0 (iPhone; CPU iPhone OS 26_5_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.5 Mobile/15E148 Safari/604.1'
id=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin)["devices"]
r = sorted((k, v["udid"], v["name"]) for k, l in d.items() if "iOS" in k for v in l if v["name"].startswith("iPhone"))
print(r[-1][1]); print("simulator:", r[-1][0].split(".")[-1], r[-1][2], file=sys.stderr)')
xcrun simctl boot "$id"
( which xcodegen > /dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install -q xcodegen ) > /dev/null 2>&1
cd "$here" && xcodegen -q
xcodebuild build-for-testing -project WalletUI.xcodeproj -scheme WalletUI -destination "id=$id" -derivedDataPath /tmp/dd > "$out/build.log" 2>&1 || { grep -E "error:" "$out/build.log" | head; exit 1; }
xcrun simctl bootstatus "$id" > /dev/null
# Face ID, as Simulator's own menu does it: enrolled, and a face that matches.
xcrun simctl spawn "$id" notifyutil -s com.apple.BiometricKit.enrollmentChanged 1
xcrun simctl spawn "$id" notifyutil -p com.apple.BiometricKit.enrollmentChanged
( while true; do xcrun simctl spawn "$id" notifyutil -p com.apple.BiometricKit_Sim.pearl.match; sleep 3; done ) > /dev/null 2>&1 & face=$!
page=$(curl -s -A "$ua" "$(get control)")
control=$(echo "$page" | grep -oE 'https://wallet.apple.com/securePassSession#[A-Za-z0-9+/=_-]+' | head -1)
echo "control link found: ${#control} characters"
for n in control ours; do
  [ $n = control ] && l=$control || l=$(get ours)
  echo "<!doctype html><meta name=viewport content='width=device-width'><h1>$n</h1><p><a style='font-size:2rem' href='$l'>LOCK</a>" > /tmp/web/$n.html
done
( cd /tmp/web && python3 -m http.server 8099 > /dev/null 2>&1 ) & web=$!
s=$(date '+%Y-%m-%d %H:%M:%S')
if [ -n "$NAME" ]; then export TEST_RUNNER_NAME="$NAME" TEST_RUNNER_CARD="$(get "$NAME")"; fi
TEST_RUNNER_OUT="$out" TEST_RUNNER_CONTROL_CARD="$(get control).pkpass" TEST_RUNNER_OUR_CARD="$(get card)" \
  xcodebuild test-without-building -project WalletUI.xcodeproj -scheme WalletUI -destination "id=$id" -derivedDataPath /tmp/dd > "$out/test.log" 2>&1
grep -E "SEEN|error:" "$out/test.log" | cut -c1-700
kill $face $web 2> /dev/null
xcrun simctl spawn "$id" log show --start "$s" --style compact \
  --predicate 'subsystem CONTAINS[c] "passkit" OR process == "passd" OR process CONTAINS[c] "Passbook"' > "$out/wallet.log" 2> /dev/null
echo "--- Wallet's own log"; grep -iE "secure ?pass|fido|binding|relying|Signature validation|Invalid data|not support|no account" "$out/wallet.log" | cut -c1-420 | sort -u -k4 | head -50
exit 0
