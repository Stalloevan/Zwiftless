# Zwiftless

Virtual shifting for a KICKR (with the Zwift Cog) and a Zwift Click, without the Zwift app.
Zwiftless runs in the background on iPhone or iPad, so you can watch Apple Fitness+, YouTube or TV and still shift.

## How it works

The Cog has no electronics. Your Click doesn't talk to the trainer: an app reads the button presses and tells the trainer how hard to be.
Zwiftless does that job:

- **Zwift shifting (default when available):** Zwiftless sends the trainer the same 24 virtual gears Zwift uses (ratio 0.75 to 5.49) through the trainer's Zwift service. The trainer does the physics itself, so it feels just like riding in Zwift.
- **Power-target fallback (ERG):** if the trainer has no Zwift service, Zwiftless works out the watts that gear, cadence, weight and grade would need and sets that as an FTMS power target about once a second.

Controls on the Click: **+** and **Y** shift harder; **B** and **–** shift easier. (Swap them in Settings.)

### Click v2 notes
- Zwift locks the **left** puck of the Click v2 to its own app; it may stop sending presses after about a minute. The **right** puck works on its own, and its **+** and **B** buttons are enough to shift both ways.
- A Click v2 puck sleeps about a minute after it last sent anything. Zwiftless resets it before then and reconnects it if needed. Presses during the 1–2 second reconnect can be missed.

### Background
The app uses iOS's `bluetooth-central` background mode and Bluetooth state restoration. It keeps working while other apps are on screen, as long as you don't swipe it away in the app switcher.

## Building

A change to `VERSION` on `main` makes GitHub Actions build an unsigned IPA (XcodeGen + xcodebuild) and attach it to a GitHub release. Sign it with your usual tool before installing.

## Credits

The Bluetooth protocol details come from the open-source projects [BikeControl / SwiftControl](https://github.com/jonasbark/swiftcontrol) and [qdomyos-zwift](https://github.com/cagnulein/qdomyos-zwift).
