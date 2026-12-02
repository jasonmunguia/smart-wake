# Smart Wake

A standalone, local-only Apple Watch experiment for one person. Choose an earliest and latest wake time, 1–28 minutes apart. The app assigns one night at a time. Alarm sessions run only when you arm a window or start a daytime test.

## First test on your watch

Open `WakeWindow.xcodeproj` in Xcode. Select the WakeWindow target, choose your team under Signing & Capabilities and use a unique bundle identifier for your own copy. Select your development-paired watch and run. The app requires watchOS 10 or later. On the watch, open **Daytime test → Start 1-minute test** or **Start 2-minute test**, lower your wrist and check that you feel the tap. Keep your usual Clock alarm at the deadline during trials.

## Connect and preview

Turn on **Sleep & heart access**. Apple presents its own consent sheet when it needs a decision and returns to Smart Wake afterward. Green means Smart Wake has evidence of both grants, or it can read heart rate and you confirmed Sleep in Settings. Returning from Settings and switching an alarm off both preserve that confirmation. Until the first sleep record arrives, the app labels the source as **Sleep access confirmed by you**. If you revoke Sleep during that interval, tap **I turned Sleep off** in Smart Wake to update the indicator. HealthKit hides the difference between a denied read and an empty store. [Apple’s permission documentation](https://developer.apple.com/documentation/healthkit/hkhealthstore/requestauthorization%28toshare%3Aread%3A%29)

In the public build, the switch becomes a read-only indicator once Apple has recorded a choice. watchOS provides no documented way to reopen those controls from the app. In the personal build, for repeat changes the development Mac can open **Settings → Health → Apps → Smart Wake**. Tapping the access switch brings the **Heart Rate** and **Sleep** controls into view. On watchOS 27 the helper also opens **Change Access** and **Review** to reach the editable switches. You choose which permissions to change. Smart Wake checks access when you return.

On the Mac, get the watch identifier with `xcrun devicectl list devices`. Run `scripts/prepare-watch-health-settings WATCH_DEVICE_ID DEVELOPMENT_TEAM` once to install the signed navigation helper, then run `scripts/watch-health-settings WATCH_DEVICE_ID` while using the watch. Use your Xcode signing team identifier. This shortcut uses the English watch Settings interface and requires a reachable, development-paired watch. The helper taps navigation rows only and runs from the installed developer tools. The first Apple permission prompt and armed alarms work independently of the Mac.

Before adding or turning on a window, Smart Wake checks that it can currently read both types in Health. An existing sleep record from any source and an existing heart-rate record are enough, including older records. For a first night with readable heart rate and no sleep records, check the Sleep switch in Apple’s settings, then tap **Sleep is on** once in Smart Wake. Turn on your chosen wake window as usual. This setup alarm sounds if enabled and taps at the latest time. It stays out of the randomized trial, even if sleep data arrives later that night. First-night alarm eligibility expires after 24 hours or when the setup alarm fires. The access indicator retains your Sleep confirmation separately. A missing record and denied read access can look identical to the app. An unsuccessful attempt leaves the switch off. **OK** takes you to Health access and automatically requests Apple’s permission sheet when a decision is still needed. After a previous decision, the switch requests Settings through the connected helper. The daytime test is available before connecting. [Apple’s HealthKit authorization guide](https://developer.apple.com/documentation/healthkit/authorizing-access-to-health-data)

Only qualifying, timely Apple Watch stages can trigger an early alarm. The 30-day sleep graph and live alarm use their own source and timing filters.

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
    xcodebuild -scheme WakeWindow -destination "id=$WATCH_SIMULATOR_ID" -parallel-testing-enabled NO test

Set `WATCH_SIMULATOR_ID` to a watch simulator from `xcrun simctl list devices`. Use a fresh watch simulator for the first-consent tests. The approval test exercises watchOS 27’s limited-history selection.

## App Store packaging

Use the **SmartWakeStore** scheme to archive the watch-only app. It embeds the watch executable and its privacy manifest in Apple's distribution container. The **WakeWindow** scheme remains the entry point for development on a paired watch.

    xcodebuild -scheme SmartWakeStore -destination 'generic/platform=iOS' -archivePath build/SmartWake.xcarchive CODE_SIGNING_ALLOWED=NO archive

This command checks local packaging. Distribution requires signing through Xcode and validation in App Store Connect. The store configuration uses separate bundle identifiers, so a TestFlight installation starts with its own trial history and Health permissions.

All trial records stay in the app's local preferences. Uninstalling the watch app can remove its history.
