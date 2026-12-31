#!/bin/bash
# Screenshots of the watch app in the simulator. Run from apple/ after building into build/sim.
set -euo pipefail
app=$(find build/sim -name PinchRemoteWatch.app -maxdepth 3 | head -1)
runtime=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["platform"]=="watchOS" and r["isAvailable"]][-1])')
mkdir -p build/screens
shoot() {
  local size=$1 udid=$2 name=$3; shift 3
  xcrun simctl terminate "$udid" app.pinchremote.watchkitapp 2>/dev/null || true
  xcrun simctl launch "$udid" app.pinchremote.watchkitapp "$@" >/dev/null
  sleep 6
  xcrun simctl io "$udid" screenshot "build/screens/$size-$name.png" >/dev/null 2>&1
}
face() {
  local size=$1 udid
  local type
  type=$(xcrun simctl list devicetypes -j | python3 -c 'import json,sys; print([d["identifier"] for d in json.load(sys.stdin)["devicetypes"] if "Series 11" in d["name"] and sys.argv[1] in d["name"]][0])' "$size")
  udid=$(xcrun simctl create "shot-$size" "$type" "$runtime")
  xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" >/dev/null
  xcrun simctl install "$udid" "$app"
  shoot "$size" "$udid" warmup -demo ready
  for state in ready lit searching unpaired; do shoot "$size" "$udid" "main-$state" -demo $state; done
  for page in settings slot keyboard gamepad pinch; do shoot "$size" "$udid" "$page" -demo ready -page $page; done
  shoot "$size" "$udid" pair -demo code -page pair
}
face 42mm & a=$!
face 46mm & b=$!
wait $a; wait $b
