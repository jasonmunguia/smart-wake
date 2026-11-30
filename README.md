# Smart Wake

A standalone, local-only Apple Watch experiment for one person. Choose an earliest and latest wake time, 1–28 minutes apart. The app assigns one night at a time. Alarm sessions run only when you arm a window or start a daytime test.

## First test on your watch

Open `WakeWindow.xcodeproj` in Xcode. Select the WakeWindow target, choose your team under Signing & Capabilities and use a unique bundle identifier for your own copy. Select your development-paired watch and run. The app requires watchOS 10 or later. On the watch, open **Daytime test → Start 1-minute test** or **Start 2-minute test**, lower your wrist and check that you feel the tap. Keep your usual Clock alarm at the deadline during trials.

## Connect and preview

Scroll to **Sleep & heart access** at the bottom of the watch app, tap **Connect** and allow Sleep and Heart Rate. Smart Wake checks for readable watch sleep stages from the last 30 days and a pulse from the last 15 minutes. It checks again before arming. If either is missing, attempting to add or enable a window shows a brief switch animation and leaves the alarm off. Tap **OK** to scroll to Health access. **Connect** opens the initial permission request. After that, **Permission steps** shows where to change the switches and **Check readings** verifies what the watch can read. On the watch open Settings → Health → Apps → Smart Wake. On a new watch, record a night of sleep first. The daytime test works before connecting. HealthKit keeps read-permission choices private, and a successful check cannot predict overnight delivery. [Apple’s HealthKit authorization guide](https://developer.apple.com/documentation/healthkit/authorizing-access-to-health-data)

Wake windows appear first. The Results row below them previews the entire episode in a sleep-stage strip. When no stages are available, the chart displays a labeled sample night. Tap it for the full chart. Before your first trial night, the app can display an earlier watch-recorded episode. Alarm markers appear only for recorded alarm times.

Turn on **Alarm sound** and tap **Allow alarm sound** to grant notification permission. At the alarm the app requests the standard watchOS notification sound alongside the repeating wrist alert. Use **Preview alert** to try it. Silent Mode, Focus and notification settings affect audible delivery. An armed Smart Wake alarm runs on the watch independently of the iPhone and Mac.

## Each evening

1. Choose the earliest time you are willing to wake and the latest time you need the alarm. Arm before falling asleep. Bedtime can vary. Keep a separate Apple Clock backup at the latest time.
2. Tap a time range to edit its bounds, or tap **+** next to Wake windows. Switch on the window for the next wake-up. The row shows its assigned alarm. One trial window can be active at a time. Switching it off before the deadline and rearming reuses the assigned condition. Each three-night block draws Adaptive, Fixed, and AutoSleep once in random order. Skipped or failed assignments stay in history.
3. Within the portion of the window selected for that trial, **Adaptive** can wake you after 30 seconds of unambiguous Apple Watch Core sleep ending within the past 30 seconds, regardless of total sleep duration. The alarm waits until the deadline if a qualifying stage never arrives. **Fixed** requests the same alert at the deadline. Overnight stage availability is unverified.
4. On **AutoSleep** nights, Smart Wake stays silent. Set the same final time and window in AutoSleep, enable Light Sleep and turn Arousal off. The next morning enter the actual alarm time. Leave AutoSleep's alarm off on the other two nights. There is no integration with AutoSleep's private data.
5. Rate grogginess within 30 minutes and note whether the assigned alarm woke you. Take the optional five-tap reaction check at a consistent interval after waking. Log daytime sleepiness 4–12 hours later. This brief reaction check has no clinical validation.

## How decisions change

The initial limit is ten minutes early, within the selected bounds. The app compares Adaptive with Fixed and AutoSleep within each randomized block. All timely, confirmed morning ratings count, including Adaptive deadline nights. Only the Fixed comparison guides the next alarm. Expansion requires a mean benefit of at least one grogginess point, improvement in at least two thirds of rated pairs, and three actual early wakes with better mornings and equal or better daytime ratings. The limit can reach five minutes beyond the lower median successful lead. Three five-minute wins still allow at most ten minutes early. With sufficient evidence of poor outcomes the app favors the deadline, allowing a five-minute probe every fourth block. These are prototype thresholds.

Results show a retrospective stage chart, the alarm time, usable and assigned nights, grogginess, minutes early, daytime sleepiness and reaction times. The paired comparisons omit missing and unconfirmed outcomes. Review the usable counts when interpreting them. Small samples, knowledge of the assignment and manual benchmark timing limit what the trial can establish. It measures personal morning and daytime outcomes. Minimum sleep need and long-term health effects remain open questions.

## Heart-rate calibration

During the watch alarm session the app reads passive Apple Watch heart-rate samples already available in HealthKit. At the tap it records how old the latest reading was and, when coverage permits, the difference between recent and earlier median pulse. The recent interval needs readings in two distinct minutes in the last 15 minutes, including one within five minutes. The baseline needs three distinct minutes 15–90 minutes before the tap. Overnight baselines start no earlier than arming. Missing coverage stays missing. This feature is observational and has no vote in alarm timing. The app initiates no workout or continuous pulse measurement. Battery cost and the feature's value require on-watch testing.

Walch and colleagues tested movement and optical heart rate against laboratory sleep recordings. Their [paper](https://doi.org/10.1093/sleep/zsz180) and [reference implementation](https://github.com/ojwalch/sleep_classifiers) give a basis for evaluating candidate signals. Smart Wake's pulse feature and alarm policy have separate validation needs.

## Local verification

From this directory:

    swiftc Watch/Trial.swift Tests/main.swift -o /tmp/WakeWindowChecks && /tmp/WakeWindowChecks
    xcodebuild -scheme WakeWindow -destination 'generic/platform=watchOS Simulator' build

All trial records stay in the app's local preferences. Uninstalling the watch app can remove its history.
