# Zwiftless

Virtual shifting for a KICKR (with the Zwift Cog) and a Zwift Click, without the Zwift app.
Zwiftless runs in the background on iPhone or iPad, so you can watch Apple Fitness+, YouTube or TV and still shift.

## How it works

The Cog has no electronics. Your Click doesn't talk to the trainer: an app reads the button presses and tells the trainer how hard to be.
Zwiftless does that job:

- **Zwift shifting (default when available):** Zwiftless sends the trainer the same 24 virtual gears Zwift uses (ratio 0.75 to 5.49) through the trainer's Zwift service. The trainer does the physics itself, so it feels just like riding in Zwift.
- **Power-target fallback (ERG):** if the trainer has no Zwift service, Zwiftless works out the watts that gear, cadence, weight and grade would need and sets that as an FTMS power target about once a second.

Controls on the Click: **+** and **Y** shift harder; **B** and **–** shift easier. (Swap them in Settings.)

### Routes
- **Built-in courses:** 19 made-up routes in four groups: rolling hills, flat, climbs and intervals.
- **GPX import:** load any course with elevation (Strava, RideWithGPS, Garmin Connect, Komoot) from the Files app.
- As you ride, the route's grade at your position is sent to the trainer. **Hill difficulty** (Settings, default 50%) scales how steep it feels, like Zwift's trainer difficulty. Speed and distance use the real grade.
- An elevation profile shows where you are, the current grade, the next hill change (how steep, how soon) and how far is left.

### Ride tracking
- Tap **Start ride**. Zwiftless records time, distance, speed, power, cadence, elevation and calories every second, and auto-pauses when you stop pedaling.
- Speed comes from your power, weight and the grade (a simple road model, like a game), not from the flywheel.
- Finished rides are kept in the **History** tab, with power and elevation charts. A ride in progress is saved every minute, so it survives the app being closed.

### Live Activity
Your gear, power, cadence, speed and ride progress (route bar, grade, distance left, time) show on the Lock Screen and in the Dynamic Island. By default it appears when you start a ride and goes away when you finish. In Settings you can choose Off, During rides, or Whenever the trainer is connected. (iOS only lets an app start a Live Activity while it's on screen; after that it keeps updating from the background.)

### Floating stats
Gear, power, cadence, speed, ride progress and the next hill change in a picture-in-picture window that floats over other apps. The next-hill box turns solid orange within 100 m of the change. During a ride it opens when you leave Zwiftless (there's a Settings switch) and closes when you come back; the button at the top right of the Ride tab opens it any time. Its back and forward buttons shift easier and harder, with no Click needed. It's silent and uses a mixing audio session, so other apps' video should keep playing. iOS shows only one picture-in-picture window at a time, so the video itself has to stay in its own app.

### History
Averages per ride for the last 7, 30 or 365 days or all time, plus every ride with its charts.

### Click v2 notes
- Zwift locks the **left** puck of the Click v2 to its own app; it may stop sending presses after about a minute. The **right** puck works on its own, and its **+** and **B** buttons are enough to shift both ways.
- A Click v2 puck sleeps about a minute after it last sent anything. Zwiftless resets it before then and reconnects it if needed. Presses during the 1–2 second reconnect can be missed.

### Background
The app uses iOS's `bluetooth-central` background mode and Bluetooth state restoration. It keeps working while other apps are on screen, as long as you don't swipe it away in the app switcher.

## Building

A change to `VERSION` on `main` makes GitHub Actions build an unsigned IPA (XcodeGen + xcodebuild) and attach it to a GitHub release. Sign it with your usual tool before installing.

Pushing to a `ui-check` branch runs the app in the simulator with demo data and puts screenshots on a `ui-shots` branch.

## Credits

The Bluetooth protocol details come from the open-source projects [BikeControl / SwiftControl](https://github.com/jonasbark/swiftcontrol) and [qdomyos-zwift](https://github.com/cagnulein/qdomyos-zwift).
