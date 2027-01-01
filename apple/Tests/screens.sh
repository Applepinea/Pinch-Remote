#!/bin/bash
# Screenshots in the simulator: `screens.sh 42mm`, `screens.sh 46mm` or `screens.sh phone`. Booting
# more than one on a machine is too much for it. Run from apple/ after building into build/sim.
set -euo pipefail
app=$(find build/sim -path "*watchsimulator/PinchRemoteWatch.app" -maxdepth 6 | head -1)
runtime=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["platform"]=="watchOS" and r["isAvailable"]][-1])')
mkdir -p build/screens build/stacks
# Simulated apps are ordinary processes here, so a crash shows as a missing one.
# The stack tells a hang from a simulator that is merely slow.
alive() {
  kill -0 "$1" 2>/dev/null || { echo "CRASHED: $2"; touch build/crashed; return; }
  echo "$(date +%T) $2: age and cpu $(ps -o etime=,time= -p "$1"), load $(sysctl -n vm.loadavg)"
  sample "$1" 1 -mayDie 2>/dev/null | grep -A45 'Call graph' > "build/stacks/$2.txt" || true
}
shoot() {
  local size=$1 udid=$2 name=$3; shift 3
  xcrun simctl terminate "$udid" app.pinchremote.watchkitapp 2>/dev/null || true
  local pid
  pid=$(xcrun simctl launch "$udid" app.pinchremote.watchkitapp "$@" -AppleLanguages "(zh-Hans)" | awk '{print $NF}')
  sleep 6
  alive "$pid" "$size-$name"
  xcrun simctl io "$udid" screenshot "build/screens/$size-$name.png" >/dev/null 2>&1
}
# The same screen again after a while, to see whether it only needed time.
late() { sleep 15; xcrun simctl io "$2" screenshot "build/screens/$1-$3-late.png" >/dev/null 2>&1; }
face() {
  local size=$1 udid
  local type
  type=$(xcrun simctl list devicetypes -j | python3 -c 'import json,sys; print([d["identifier"] for d in json.load(sys.stdin)["devicetypes"] if "Series 11" in d["name"] and sys.argv[1] in d["name"]][0])' "$size")
  udid=$(xcrun simctl create "shot-$size" "$type" "$runtime")
  xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" >/dev/null
  xcrun simctl install "$udid" "$app"
  shoot "$size" "$udid" warmup -demo ready
  for state in searching ready lit both gyro pairing searching; do shoot "$size" "$udid" "main-$state" -demo $state; [ $state != searching ] || late "$size" "$udid" "main-searching"; done
  for page in settings slot keyboard gyro crown pinch; do shoot "$size" "$udid" "$page" -demo ready -page $page; done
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
    pid=$(xcrun simctl launch "$udid" app.pinchremote -demo $([ $look = dark ] && echo both || echo none) -AppleLanguages "(zh-Hans)" | awk '{print $NF}'); sleep 8
    alive "$pid" "phone-$look"
    xcrun simctl io "$udid" screenshot "build/screens/phone-$look.png" >/dev/null 2>&1
    late phone "$udid" "$look"
    # The home screen shows whether the icon follows the system.
    xcrun simctl terminate "$udid" app.pinchremote 2>/dev/null || true
    sleep 4; xcrun simctl io "$udid" screenshot "build/screens/home-$look.png" >/dev/null 2>&1
  done
  # The icon, on the real home screen. Pictures go into the result bundle.
  xcodebuild test -project PinchRemote.xcodeproj -scheme HomeTests -destination "id=$udid" -derivedDataPath build/home \
    -resultBundlePath build/home.xcresult CODE_SIGN_IDENTITY=- ARCHS=x86_64 2>&1 | grep -E 'error|Test Case|TEST|XCTAssert|failed' | tail -30 || true
  xcrun xcresulttool export attachments --path build/home.xcresult --output-path build/screens/home || true
}
# Every language, on the smallest watch or an iPhone: `screens.sh languages Watch` or `languages Phone`.
languages() {
  local os=iOS type=iPhone-16 rt udid
  [ "$1" = Phone ] || { os=watchOS; type=$(xcrun simctl list devicetypes -j | python3 -c 'import json,sys; print([d["identifier"] for d in json.load(sys.stdin)["devicetypes"] if "Series 11" in d["name"] and "42mm" in d["name"]][0].split(".")[-1])'); }
  rt=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["platform"]==sys.argv[1] and r["isAvailable"]][-1])' "$os")
  udid=$(xcrun simctl create shot-languages "com.apple.CoreSimulator.SimDeviceType.$type" "$rt")
  xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" >/dev/null
  local failed=0
  xcodebuild test -project PinchRemote.xcodeproj -scheme "LanguageTests$1" -destination "id=$udid" -derivedDataPath build/languages \
    -resultBundlePath build/languages.xcresult CODE_SIGN_IDENTITY=- ARCHS=x86_64 > build/languages.log 2>&1 || failed=1
  grep -E 'error:|SCREEN|Test Case|TEST ' build/languages.log || tail -40 build/languages.log
  xcrun xcresulttool export attachments --path build/languages.xcresult --output-path build/screens || true
  return $failed
}
if [ "$1" = languages ]; then languages "$2"; exit; fi
if [ "$1" = phone ]; then phone; [ ! -e build/crashed ]; exit; fi
face "$1"
[ ! -e build/crashed ]
