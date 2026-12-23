#!/bin/bash
# Screenshots of each screen on a small phone, a large phone and an iPad, plus the floating window.
APP=build/Build/Products/Debug-iphonesimulator/Zwiftless.app
ID=com.stalloevan.zwiftless
mkdir -p shots
RT=$(xcrun simctl list runtimes -j | python3 -c "import json,sys;print([r['identifier'] for r in json.load(sys.stdin)['runtimes'] if r['isAvailable'] and 'iOS' in r['identifier']][-1])")
xcrun simctl list devicetypes > shots/types.txt; echo "$RT" >> shots/types.txt
device() { xcrun simctl create "$1" "com.apple.CoreSimulator.SimDeviceType.$2" "$RT"; }
run() {
  local dev=$1 name=$2; shift 2
  xcrun simctl terminate "$dev" $ID 2>/dev/null
  xcrun simctl launch "$dev" $ID "$@"; sleep 6
  xcrun simctl io "$dev" screenshot --type=jpeg "shots/$name.jpg"
}
for pair in "small iPhone-SE-3rd-generation" "large iPhone-16-Pro" "pad iPad-Pro-11-inch-M4-8GB"; do
  set -- $pair; n=$1
  D=$(device "$n" "$2") || continue
  xcrun simctl boot "$D"; xcrun simctl bootstatus "$D" -b >/dev/null
  xcrun simctl install "$D" $APP
  run "$D" "$n-1-idle" -demo idle
  run "$D" "$n-2-route" -demo route
  xcrun simctl launch "$D" com.apple.Preferences; sleep 6
  xcrun simctl io "$D" screenshot --type=jpeg "shots/$n-3-left-app.jpg"
  run "$D" "$n-4-free" -demo free
  run "$D" "$n-5-history" -demo idle -tab history
  run "$D" "$n-6-detail" -demo idle -tab history -detail YES
  run "$D" "$n-7-settings" -demo idle -tab settings
  xcrun simctl shutdown "$D"
done
ls -la shots
