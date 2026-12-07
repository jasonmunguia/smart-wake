# Smart Wake

<p align="center">
  <img src="Assets.xcassets/AppIcon.appiconset/Sunrise.png" alt="Smart Wake’s apricot sun rising over violet hills" width="192" height="192">
</p>

Built by [Jason Munguia](https://github.com/jasonmunguia) · [Copyright © 2026](NOTICE) · [Apache 2.0 license](LICENSE) · [Research data credits](research/sleep-staging/README.md)

A standalone, local-only Apple Watch experiment for one person. Choose an earliest and latest wake time, 1–90 minutes apart. Tap **+** to create a window or tap a saved window’s time to edit it. Drag either handle on the [green arch](docs/wake-window-dial.png), or tap a handle and turn the physical Digital Crown. Each short mark represents one minute. Longer marks fall every five minutes. Turn the Crown to set **Earliest**, tap **Next** in the center of the arc, then turn it to set **Latest** and tap **Save**. A slow adjustment gives one wrist click per minute. Fast adjustments space the clicks so that feedback keeps up with your finger. Pressing the Crown takes you to the watch Home Screen. For a running alarm, choose **Turn off to edit** first. For longer windows, Smart Wake monitors the final 28 minutes so the deadline and alert fit within Apple’s 30-minute smart-alarm session. The app assigns one night at a time. Alarm sessions run only when you arm a window or start a daytime test. [Apple’s runtime limits](https://developer.apple.com/documentation/watchkit/using-extended-runtime-sessions)

## First test on your watch

Open `WakeWindow.xcodeproj` in Xcode. Select the WakeWindow target, choose your team under Signing & Capabilities and use a unique bundle identifier for your own copy. Select your development-paired watch and run. The app requires watchOS 10 or later. On the watch, open **Daytime test → Start 1-minute test** or **Start 2-minute test**, lower your wrist and check that you feel the tap. Keep your usual Clock alarm at the deadline during trials.

## Connect and preview

Turn on **Use sleep & heart data** on the watch. Apple presents its consent sheet the first time. Turning the switch off pauses Smart Wake’s Health reads and saves that choice across launches. Turn it back on to resume with the permissions you already granted. Both personal and public builds work this way, away from a phone or Mac.

If you denied or revoked an Apple permission, open **Settings → Health → Apps → Smart Wake** on the watch to change it. On watchOS 27, tap **Change Access → Review**. Smart Wake checks again when you return. Apple only presents its automatic prompt for undecided data types. An empty Health database and a denied read can look identical to an app. [Apple’s permission documentation](https://developer.apple.com/documentation/healthkit/hkhealthstore/requestauthorization%28toshare%3Aread%3A%29)

An already armed Smart Wake alarm keeps its latest wake time while Health reads are paused. Pausing an adaptive night excludes it from learning. Re-enabling access can resume sampling within a running window.

Before adding or turning on a window, Smart Wake checks that it can currently read both types in Health. An existing sleep record from any source and an existing heart-rate record are enough, including older records. If HealthKit confirms both grants, the first-night deadline is available immediately, even before the first heart-rate or sleep record arrives. If HealthKit cannot confirm Sleep, check its switch in Apple’s settings, then tap **Sleep is on** once in Smart Wake. Turn on your chosen wake window as usual. This setup alarm sounds if enabled and taps at the latest time. It stays out of the randomized trial, even if sleep data arrives later that night. A manual first-night confirmation expires after 24 hours or when the setup alarm fires. The access indicator retains your Sleep confirmation separately. A missing record and denied read access can look identical to the app. An unsuccessful attempt leaves the switch off. **OK** takes you to Health access and automatically requests Apple’s permission sheet when a decision is still needed. If you have paused data use, **Resume data use** reconnects directly from the alert. If you tapped **+**, the dial opens as soon as access is confirmed. The daytime test is available before connecting. [Apple’s HealthKit authorization guide](https://developer.apple.com/documentation/healthkit/authorizing-access-to-health-data)

Only qualifying, timely Apple Watch stages can trigger an early alarm. The 30-day sleep graph and live alarm use their own source and timing filters.

Wake windows appear first. The Results card shows the wake date, time asleep and stage changes across the most recent main sleep. The preview grows with the watch’s text size and leaves space below the Deep label. A later nap on the same date leaves that main sleep in view. Tap the card to open its date. When sleep stages are unavailable, a sample chart is labeled **Sample night**. Pausing Health replaces the chart with **Sleep data paused**. The daytime test sits below **Use sleep & heart data** and works while Health is paused. Alarm markers appear only for recorded alarm times. [Home preview with example data](docs/home-results-preview.png)

Turn on **Alarm sound** and tap **Allow alarm sound** to grant notification permission. At the alarm the app requests the standard watchOS notification sound alongside the repeating wrist alert. Use **Daytime test** to try a scheduled alert. Silent Mode, Focus and notification settings affect audible delivery. An armed Smart Wake alarm runs on the watch independently of the iPhone and Mac.

## Sleep results

Open **Results** on the watch. Tap the date to choose **Day**, **Week**, **Month**, or **Year**. The arrows move one calendar period at a time. Day shows the longest recorded sleep ending on that date, including sleep that started the evening before. Week and Month plot hours asleep by wake date. Year plots monthly averages across recorded days. Bars show Deep, Core and REM in the same colors as the daily chart. All four stage durations are listed as averages per recorded day. Empty days are excluded from averages. Older records depend on the history you allowed Apple Health to share. The four labeled tracks show when you were Awake, in REM, Core, or Deep. The curve rounds the corners at each recorded stage change and breaks across gaps. Day opens with the full-night graph above the sleep score. Tap **Zoom in** and swipe horizontally or use the arrows to inspect up to one hour at a time. The times below the graph follow the visible interval. Tap **Full view** to return. Tap a stage to highlight its intervals and see its duration and meaning. For REM, Core and Deep, the detail also shows the percentage of total staged sleep. Gaps have no clear stage. The compact home preview uses the same timeline. Below the chart, **Wake window results** shows alarm time relative to the deadline. When both mornings in a comparison block have valid ratings in the selected period, it shows how much earlier Adaptive rang and the change in morning grogginess versus Fixed or AutoSleep, with the number of rated pairs.

**Smart Wake score** is a personal 0–100 summary. Duration earns up to 70 points using recorded sleep divided by your chosen sleep goal (initially 8 hours). Continuity earns up to 30 points using the fraction of recorded time asleep from the first sleep interval to the last. Each component rounds to the nearest whole point. Open the score to see the breakdown and adjust your goal. It is independent of the alarm and the experimental model. A score requires at least 3 hours from first to last staged sleep and at least 90% known coverage inside that interval. Sample nights and partial trial charts never receive a personal score. This formula describes the recorded episode and has no clinical validation.

Simulator examples with synthetic sleep and ratings: [Day](docs/results-simulator-example.png) · [Year](docs/year-history-example.png) · [Adaptive versus Fixed](docs/wake-comparison-example.png) · [App Store readiness and submission checklist](docs/app-store-readiness.md)

## Each evening

1. Choose the earliest time you are willing to wake and the latest time you need the alarm. Arm before falling asleep. Bedtime can vary. Keep a separate Apple Clock backup at the latest time.
2. Tap a time range to edit its bounds, or tap **+** next to Wake windows. Switch on the window for the next wake-up. The row shows its assigned alarm. One trial window can be active at a time. Switching it off before the deadline and rearming reuses the assigned condition. Each three-night block draws Adaptive, Fixed, and AutoSleep once in random order. Skipped or failed assignments stay in history.
3. Within the portion of the window selected for that trial, **Adaptive** can wake you after 30 seconds of unambiguous Apple Watch Core sleep ending within the past 30 seconds, regardless of total sleep duration. The alarm waits until the deadline if a qualifying stage never arrives. **Fixed** requests the same alert at the deadline. Overnight stage availability is unverified.
4. On **AutoSleep** nights, Smart Wake stays silent. Set the same final time and window in AutoSleep, enable Light Sleep and turn Arousal off. The next morning enter the actual alarm time. Leave AutoSleep's alarm off on the other two nights. There is no integration with AutoSleep's private data.
5. Rate grogginess within 30 minutes and note whether the assigned alarm woke you. Take the optional five-tap reaction check at a consistent interval after waking. Log daytime sleepiness 4–12 hours later. This brief reaction check has no clinical validation.

## Why the watch tapped

On the watch, open **Results → Day → Wake window results**. The dot shows where the tap was requested between your earliest and latest times. The time includes seconds. For example, a 7:45 tap in a 7:00–8:00 window is 75% through the window and 15 minutes before the deadline.

**Decision details** shows when you armed the window, when watchOS was asked to start monitoring, when it actually started, and when an early tap became eligible. On Adaptive nights it records which signals the alarm saw during eligible checks. This distinguishes fresh Core, a brief Core segment, another stage, stale readings, an empty or failed query, and a paused Health connection. Core seen before eligibility is marked separately. The wrist model records research estimates alongside the decision. Historical sleep stages added later cannot influence a past alarm.

**All alarm history → Adaptive timing** counts early and deadline taps across Adaptive nights, identifies deadlines with a zero early allowance, and shows unrecorded outcomes separately. Fixed alarms and first-night setup deliberately use the deadline. AutoSleep times are entered by the wearer. An alert timestamp records the request to watchOS. Your morning check-in records whether the tap woke you.

## How decisions change

The initial limit is ten minutes early, within the selected bounds. The app compares Adaptive with Fixed and AutoSleep within each randomized block. All timely, confirmed morning ratings count, including Adaptive deadline nights. Only the Fixed comparison guides the next alarm. Expansion requires a mean benefit of at least one grogginess point, improvement in at least two thirds of rated pairs, and three actual early wakes with better mornings and equal or better daytime ratings. The limit can reach five minutes beyond the lower median successful lead. Three five-minute wins still allow at most ten minutes early. With sufficient evidence of poor outcomes the app favors the deadline, allowing a five-minute probe every fourth block. These are prototype thresholds.

Results show a retrospective stage chart, the alarm time, usable and assigned nights, grogginess, minutes early, daytime sleepiness and reaction times. The paired comparisons omit missing and unconfirmed outcomes. Review the usable counts when interpreting them. Small samples, knowledge of the assignment and manual benchmark timing limit what the trial can establish. It measures personal morning and daytime outcomes. Minimum sleep need and long-term health effects remain open questions.

## Heart-rate calibration

During the watch alarm session the app reads passive Apple Watch heart-rate samples already available in HealthKit. At the tap it records how old the latest reading was and, when coverage permits, the difference between recent and earlier median pulse. The recent interval needs readings in two distinct minutes in the last 15 minutes, including one within five minutes. The baseline needs three distinct minutes 15–90 minutes before the tap. Overnight baselines start no earlier than arming. Missing coverage stays missing. This feature is observational and has no vote in alarm timing. The app initiates no workout or continuous pulse measurement. Battery cost and the feature's value require on-watch testing.

Walch and colleagues tested movement and optical heart rate against laboratory sleep recordings. Their [paper](https://doi.org/10.1093/sleep/zsz180) and [reference implementation](https://github.com/ojwalch/sleep_classifiers) give a basis for evaluating candidate signals. Smart Wake's pulse feature and alarm policy have separate validation needs.

## Trained sleep-stage models

The wrist-motion study compares pulse alone, motion alone and both signals on the same scored sleep intervals. A separate compact model runs locally during adaptive wake windows, the first-night deadline window, and daytime tests. It requests accelerometer readings during that session, clears the raw bins after each 30-second interval, and saves stage estimates with their measurement and delivery times. Results shows the latest estimate and the number of complete intervals scored. The estimate uses motion alone when pulse is stale. Sleep & heart access pauses the sampler. Alarm timing follows the trial policy above. [Wrist-motion model and evaluation](research/sleep-staging/MOTION.md) · [Original pulse study](research/sleep-staging/README.md)

For a physical signal check after installing this version, wear and unlock the watch and start the two-minute daytime test. Then open Results and look for **Wrist estimates**. A daytime reading checks sensor delivery. Overnight trials measure availability and battery cost. The label for true sleep stage requires an independent EEG or sleep-lab recording.

## Local verification

From this directory:

    swiftc Watch/Trial.swift Tests/main.swift -o /tmp/WakeWindowChecks && /tmp/WakeWindowChecks
    xcodebuild -scheme WakeWindow -destination 'generic/platform=watchOS Simulator' build
    xcodebuild -scheme WakeWindow -destination "id=$WATCH_SIMULATOR_ID" -parallel-testing-enabled NO test

Set `WATCH_SIMULATOR_ID` to a watch simulator from `xcrun simctl list devices`. Use a fresh watch simulator for the first-consent tests. The approval test exercises watchOS 27’s limited-history selection.

## Install through iPhone

Use the **SmartWakeStore** scheme with the paired iPhone selected. The iPhone app embeds Smart Wake for Apple Watch and shows whether Apple reports it installed. If automatic app installation is off, open **Watch → My Watch → Available Apps → Smart Wake → Install** on the iPhone. Open Smart Wake on the watch to grant Health access and set a wake window. The watch can then run independently. This installation uses separate permissions and trial history from the personal WakeWindow scheme.

To check the distribution archive locally:

    xcodebuild -scheme SmartWakeStore -destination 'generic/platform=iOS' -archivePath build/SmartWake.xcarchive CODE_SIGNING_ALLOWED=NO archive

This command checks local packaging. Distribution requires signing through Xcode and validation in App Store Connect. The store configuration uses separate bundle identifiers, so a TestFlight installation starts with its own trial history and Health permissions.

All trial records stay in the app's local preferences. Uninstalling the watch app can remove its history.
