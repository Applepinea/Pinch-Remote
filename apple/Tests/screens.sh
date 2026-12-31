#!/bin/bash
# Screenshots in the simulator: `screens.sh watch` or `screens.sh phone`. Booting all of them on
# one machine is too much for it. Run from apple/ after building into build/sim.
set -euo pipefail
app=$(find build/sim -path "*watchsimulator/PinchRemoteWatch.app" -maxdepth 6 | head -1)
runtime=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["platform"]=="watchOS" and r["isAvailable"]][-1])')
mkdir -p build/screens
# Simulated apps are ordinary processes here, so a crash shows as a missing one.
alive() { kill -0 "$1" 2>/dev/null || { echo "CRASHED: $2"; touch build/crashed; }; }
shoot() {
  local size=$1 udid=$2 name=$3; shift 3
  xcrun simctl terminate "$udid" app.pinchremote.watchkitapp 2>/dev/null || true
  local pid
  pid=$(xcrun simctl launch "$udid" app.pinchremote.watchkitapp "$@" | awk '{print $NF}')
  sleep 6
  alive "$pid" "$size-$name"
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
  local app udid rt pid
  app=$(find build/sim -path "*iphonesimulator/PinchRemote.app" -maxdepth 6 | head -1)
  rt=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["platform"]=="iOS" and r["isAvailable"]][-1])')
  udid=$(xcrun simctl create shot-phone com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$rt")
  xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" >/dev/null
  xcrun simctl install "$udid" "$app"
  for look in light dark; do
    xcrun simctl ui "$udid" appearance $look
    xcrun simctl terminate "$udid" app.pinchremote 2>/dev/null || true
    pid=$(xcrun simctl launch "$udid" app.pinchremote -demo $([ $look = dark ] && echo both || echo none) | awk '{print $NF}'); sleep 8
    alive "$pid" "phone-$look"
    xcrun simctl io "$udid" screenshot "build/screens/phone-$look.png" >/dev/null 2>&1
  done
}
if [ "$1" = phone ]; then phone; [ ! -e build/crashed ]; exit; fi
face 42mm & a=$!
face 46mm & b=$!
wait $a; wait $b
[ ! -e build/crashed ]
