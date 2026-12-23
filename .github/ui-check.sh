#!/bin/bash
APP=build/Build/Products/Debug-iphonesimulator/Zwiftless.app
ID=com.stalloevan.zwiftless
mkdir -p shots
RT=$(xcrun simctl list runtimes -j | python3 -c "import json,sys;print([r['identifier'] for r in json.load(sys.stdin)['runtimes'] if r['isAvailable'] and 'iOS' in r['identifier']][-1])")
D=$(xcrun simctl create pad com.apple.CoreSimulator.SimDeviceType.iPad-Pro-11-inch-M4-8GB "$RT")
xcrun simctl boot "$D"; xcrun simctl bootstatus "$D" -b >/dev/null
xcrun simctl install "$D" $APP
t() { n=$1; shift
  xcrun simctl terminate "$D" $ID; rm -f "$(xcrun simctl get_app_container "$D" $ID data)/Documents/pip.txt"
  xcrun simctl launch "$D" $ID -demo route "$@"; sleep 10
  xcrun simctl io "$D" screenshot --type=jpeg shots/$n-in.jpg
  xcrun simctl launch "$D" com.apple.Preferences; sleep 12
  xcrun simctl io "$D" screenshot --type=jpeg shots/$n-out.jpg
  cp "$(xcrun simctl get_app_container "$D" $ID data)/Documents/pip.txt" shots/$n.txt
}
t a-behind
t b-front -front YES
t c-front-notb -front YES -notb YES
t d-behind-notb -notb YES
xcrun simctl spawn "$D" log show --last 3m --predicate 'process == "Zwiftless"' 2>/dev/null | grep -iE "pip|pictureinpicture|samplebuffer|error" | tail -60 > shots/log.txt
ls shots
