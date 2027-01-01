#!/bin/bash
# Opens every screen in every language, on the smallest watch or on an iPhone: `languages.sh Watch` or
# `languages.sh Phone`. Run from apple/ after `xcodegen generate`. What was on the screens goes into the
# output, pictures of them into build/screens.
set -euo pipefail
os=iOS name="iPhone 16"
[ "$1" = Phone ] || { os=watchOS; name="Series 11 (42mm)"; }
type=$(xcrun simctl list devicetypes -j | python3 -c 'import json,sys; print([d["identifier"] for d in json.load(sys.stdin)["devicetypes"] if d["name"].endswith(sys.argv[1])][0])' "$name")
runtime=$(xcrun simctl list runtimes -j | python3 -c 'import json,sys; print([r["identifier"] for r in json.load(sys.stdin)["runtimes"] if r["platform"]==sys.argv[1] and r["isAvailable"]][-1])' "$os")
udid=$(xcrun simctl create shot-languages "$type" "$runtime")
xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" >/dev/null
mkdir -p build/screens
failed=0
xcodebuild test -project PinchRemote.xcodeproj -scheme "LanguageTests$1" -destination "id=$udid" -derivedDataPath build/languages \
  -resultBundlePath build/languages.xcresult CODE_SIGN_IDENTITY=- ARCHS=x86_64 > build/languages.log 2>&1 || failed=1
grep -E 'error:|SCREEN|Test Case|TEST ' build/languages.log || tail -40 build/languages.log
xcrun xcresulttool export attachments --path build/languages.xcresult --output-path build/screens || true
exit $failed
