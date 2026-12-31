#!/bin/bash
# Screenshots in the simulator: `screens.sh watch` or `screens.sh phone`. Booting all of them on
# one machine is too much for it. Run from apple/ after building into build/sim.
set -euo pipefail
app=$(find build/sim -path "*watchsimulator/PinchRemoteWatch.app" -maxdepth 6 | head -1)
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
  for state in ready lit both gyro searching pairing; do shoot "$size" "$udid" "main-$state" -demo $state; done
  for page in settings slot keyboard gyro pinch; do shoot "$size" "$udid" "$page" -demo ready -page $page; done
}
phone() {
  local app udid rt
  app=$(find build/sim -path "*iphonesimulator/PinchRemote.app" -maxdepth 6 | head -1)
  rt=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["platform"]=="iOS" and r["isAvailable"]][-1])')
  udid=$(xcrun simctl create shot-phone com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$rt")
  xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" >/dev/null
  xcrun simctl install "$udid" "$app"
  for look in light dark; do
    xcrun simctl ui "$udid" appearance $look
    xcrun simctl launch "$udid" app.pinchremote >/dev/null; sleep 8
    xcrun simctl io "$udid" screenshot "build/screens/phone-$look.png" >/dev/null 2>&1
  done
}
if [ "$1" = phone ]; then phone; exit; fi
face 42mm & a=$!
face 46mm & b=$!
wait $a; wait $b
