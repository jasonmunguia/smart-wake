# Smart Wake

A standalone, local-only Apple Watch experiment for one person. Choose an earliest and latest wake time, 1–28 minutes apart. The app assigns one night at a time. Nothing runs until you arm it.

## First test on your watch

Open `WakeWindow.xcodeproj` in Xcode. Select the WakeWindow target, choose your team under Signing & Capabilities and use a unique bundle identifier for your own copy. Select your development-paired watch and run. The app requires watchOS 10 or later. On the watch, open **Daytime test → Start 2-minute test**, lower your wrist and check that you feel the tap. Keep your usual Clock alarm at the deadline during trials.

## Each evening

1. Arm before falling asleep. Bedtime can vary. Choose how many hours of observed sleep to protect (default 8). Keep a separate Apple Clock backup at the latest time.
2. Tap a time range to edit its bounds and minimum sleep, or choose **Add window**. Switch on the window for the next wake-up. One trial window can be active at a time. Switching it off before the deadline and rearming reuses the assigned condition. Each three-night block draws Adaptive, Fixed, and AutoSleep once in random order. Skipped or failed assignments stay in history.
3. Open **Sleep & heart access** to grant read access. **Adaptive** requires at least 30 seconds of unambiguous Apple Watch Core sleep ending within the past 30 seconds, plus the protected sleep duration since arming in the current episode. Duplicate records count once. Gaps and conflicting stages contribute zero minutes, and a gap of an hour starts a new episode. The alarm waits until the deadline if evidence is missing. **Fixed** requests the same alert at the deadline. Overnight stage availability is unverified.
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
