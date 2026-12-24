#!/usr/bin/env bash
# Tests the Smart Tap reader (android/.../smarttap/SmartTapSession.java) on
# this computer against a simulated Google Wallet phone. Needs a JDK and Node.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$(mktemp -d)"
javac -d "$out" "$here/../../android/app/src/main/java/com/vesopa/go/smarttap/SmartTapSession.java" "$here/SmartTapCheck.java"
java -Dsim="$here/wallet_sim.js" -cp "$out" SmartTapCheck
