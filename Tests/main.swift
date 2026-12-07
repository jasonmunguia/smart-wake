import Foundation

var count = 0
func check(_ condition: Bool, _ name: String) {
    guard condition else { fatalError("Failed: " + name) }
    count += 1
}
var cal = Calendar(identifier: .gregorian)
cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
let now = ISO8601DateFormatter().date(from: "2026-11-29T07:00:00Z")!
let dates = Trial.bounds(from: 1435, to: 10, now: now, calendar: cal)!
check(dates.1.timeIntervalSince(dates.0) == 900, "overnight window")
check(Trial.bounds(from: 600, to: 600, now: now) == nil, "zero window")
check(Trial.bounds(from: 600, to: 691, now: now) == nil, "over 90 minutes")
check(HealthConnection.checked(sleep: false, heart: false, confirmedAt: nil, now: now, bothGrantsKnown: true) == .firstNight, "both confirmed grants allow deadline-only setup on an empty watch")
let long = Trial.bounds(from: 1410, to: 60, now: now, calendar: cal)!
check(long.1.timeIntervalSince(long.0) == 5400, "90 minutes across midnight")
check(long.1.timeIntervalSince(Trial.monitoringStart(earliest: long.0, latest: long.1)) == 1680, "deadline stays inside watch runtime")
check(Trial.monitoringStart(earliest: dates.0, latest: dates.1) == dates.0, "short window monitors from opening")
var dial = WakeWindow(start: 1430, end: 15)
dial.turn(by: 10, earliest: false)
check(dial.start == 1430 && dial.end == 25, "latest handle moves independently")
dial.turn(by: 14, earliest: true)
check(dial.start == 4 && dial.end == 25, "earliest handle wraps through midnight")
dial.turn(by: 75, earliest: false)
check(dial.end == 100 && dial.start == 10 && dial.minutes == 90, "overlap pushes opposite handle at upper limit")
dial.turn(by: 100, earliest: true)
check(dial.start == 110 && dial.end == 111 && dial.minutes == 1, "handles cannot invert")
check(HealthConnection.checked(sleep: false, heart: true, confirmedAt: nil, now: now, bothGrantsKnown: true) == .firstNight, "verified Health grants permit first-night deadline")
check(Trial.bounds(from: -1, to: 10, now: now) == nil, "invalid start")
let spring = ISO8601DateFormatter().date(from: "2026-03-08T07:00:00Z")!
check(Trial.bounds(from: 115, to: 125, now: spring, calendar: cal) == nil, "DST missing end")
var n = Night(block: 0, arm: .adaptive, earliest: now, latest: now.addingTimeInterval(900), allowance: 10)
func trigger(_ seconds: Double, _ core: Bool = true) -> Trigger? {
    Trigger.decide(n, at: now.addingTimeInterval(seconds), core: core)
}
check(trigger(-1) == nil && trigger(299) == nil, "no premature wake")
check(trigger(300) == .core, "fresh Core can wake without an onset or accumulated duration")
n.protectedMinutes = 480
n.observedSleepMinutes = 2
check(trigger(300) == .core && trigger(300,false) == nil, "legacy duration setting cannot override stage and window")
check(trigger(300) == .core && trigger(899,false) == nil, "eligible window")
check(trigger(900,false) == .deadline, "missing motion deadline")
check(Trigger.decide(n, at: now.addingTimeInterval(300), core: true, healthDataPaused: true) == nil, "paused health suppresses a stale early signal")
check(Trigger.decide(n, at: n.latest, core: true, healthDataPaused: true) == .deadline, "pausing preserves the assigned deadline")
n.fired = now
check(trigger(900) == nil, "no duplicate")
n.fired = nil
n.closed = true
check(trigger(900) == nil, "skip")
var history = [Night]()
for block in 0..<3 {
    for arm in [Arm.fixed,.adaptive,.benchmark] {
        var row = Night(block: block, arm: arm, earliest: now, latest: now.addingTimeInterval(900), allowance: 10)
        check(Trial.next(history).1.contains(arm), "allocation without replacement")
        if arm == .fixed {
            check(Trigger.decide(row, at: now.addingTimeInterval(880), core: true) == nil, "fixed ignores motion")
        }
        if arm == .benchmark {
            check(Trigger.decide(row, at: row.latest, core: true) == nil, "benchmark silent")
        }
        row.fired = row.latest.addingTimeInterval(arm == .adaptive ? -300 : 0)
        row.wokeToAssignedAlarm = true
        row.ratedAt = row.fired
        row.grogginess = arm == .adaptive ? 3 : 5
        row.afternoon = 4
        row.closed = true
        if arm == .adaptive && block == 0 {
            var interrupted = row
            interrupted.healthWasPaused = true
            check(row.usable && !interrupted.usable, "a night with paused adaptive monitoring is excluded from learning")
        }
        history.append(row)
    }
}
check(Trial.allowance([],window: 25) == 10, "conservative start")
check(Trial.allowance(history,window: 25) == 10, "five-minute wins do not justify a 25-minute wake")
var longer = history
for i in longer.indices where longer[i].arm == .adaptive {
    longer[i].fired = longer[i].latest.addingTimeInterval(-720)
    longer[i].ratedAt = longer[i].fired
}
check(Trial.allowance(longer,window: 25) == 17 && Trial.allowance(longer,window: 8) == 8, "gradual expansion within bounds")
var fallback = history
fallback[1].fired = fallback[1].latest
fallback[1].ratedAt = fallback[1].fired
fallback[1].grogginess = 9
check(Trial.comparisons(fallback) == [-4,2,2], "retain deadline fallbacks within assigned blocks")
check(Trial.comparisons(fallback, against: .benchmark) == [-4,2,2], "benchmark matched by block")
check(Trial.allowance(fallback,window: 25) <= 10, "insufficient actual early wakes cannot expand allowance")
var backup = history
backup[0].wokeToAssignedAlarm = false
check(Trial.comparisons(backup).count == 2, "exclude backup alarm wake")
var late = history
late[0].ratedAt = now.addingTimeInterval(4000)
check(Trial.comparisons(late).count == 2, "exclude late rating")
for i in history.indices where history[i].arm == .adaptive { history[i].afternoon = 7 }
check(Trial.allowance(history,window: 25) == 0, "daytime penalty")
for i in history.indices where history[i].arm == .adaptive { history[i].afternoon = nil }
check(Trial.allowance(history,window: 25) == 10, "unmeasured daytime limits exposure")
for i in history.indices where history[i].arm == .adaptive { history[i].grogginess = 6 }
check(Trial.allowance(history,window: 25) == 0, "prefer more sleep after poor outcomes")
check(StageEstimate(core: true,end: now).permitsEarlyWake(at: now), "fresh core stage")
check(!StageEstimate(core: false,end: now).permitsEarlyWake(at: now), "other stage")
check(!StageEstimate(core: true,end: now.addingTimeInterval(-31)).permitsEarlyWake(at: now), "stale stage")
check(!StageEstimate(core: true,end: now.addingTimeInterval(1)).permitsEarlyWake(at: now), "future stage")
func interval(_ a: Double, _ b: Double) -> DateInterval {
    DateInterval(start: now.addingTimeInterval(a*60), end: now.addingTimeInterval(b*60))
}
let episode = SleepEpisode.current(intervals: [interval(-300,-290), interval(-131,-90), interval(-100,-80), interval(-70,0)], since: now.addingTimeInterval(-400*60), at: now)
check(episode?.minutes == 121 && episode?.onset == now.addingTimeInterval(-131*60), "ignore separate nap, merge overlap, exclude awake gap")
check(SleepEpisode.current(intervals: [interval(-600,-500)], since: now.addingTimeInterval(-700*60), at: now) == nil, "stale episode")
let restored = try JSONDecoder().decode([Night].self, from: JSONEncoder().encode(history))
check(Trial.comparisons(restored) == Trial.comparisons(history), "persistent learning state")
func band(_ first: Double, _ last: Double, _ stage: String) -> SleepBand {
    SleepBand(start: now.addingTimeInterval(first), end: now.addingTimeInterval(last), stage: stage)
}
let bands = SleepBand.timeline([band(-10, 50, "Core"), band(20, 60, "Core"),
                                band(40, 45, "REM"), band(75, 110, "Deep")],
                               from: now, to: now.addingTimeInterval(100))
check(bands == [band(0, 40, "Core"), band(45, 60, "Core"), band(75, 100, "Deep")], "merged duplicates, clipped to night, preserved gaps and ambiguous stages")
check(SleepBand.timeline([], from: now, to: now.addingTimeInterval(60)).isEmpty, "empty history never fabricates stages")
let trailingConflict = SleepBand.timeline([band(-70, 0, "Core"), band(-10, 0, "Awake")], from: now.addingTimeInterval(-90), to: now)
check(StageEstimate.latest(in: trailingConflict, lastSampleEnd: now) == nil, "conflict at newest sample blocks an older fresh Core tail")
check(StageEstimate.latest(in: [band(-29,0,"Core")], lastSampleEnd: now)?.permitsEarlyWake(at: now) == false, "brief unambiguous tail alone cannot wake")
check(StageEstimate.latest(in: [band(-30,0,"Core")], lastSampleEnd: now)?.permitsEarlyWake(at: now) == true, "thirty seconds of unambiguous Core is eligible")
func pulse(_ seconds: Double, _ bpm: Double) -> (Date, Double) { (now.addingTimeInterval(-seconds), bpm) }
let baseline = [pulse(1000,52), pulse(2000,55), pulse(3000,58)]
let recent = [pulse(60,65), pulse(500,69)]
let measured = PulseSnapshot.measure(baseline + recent + [pulse(-10,140), pulse(5500,160)], at: now)
check(measured.ageSeconds == 60 && measured.deltaBPM == 12, "same-night median difference ignores future and expired readings")
check(PulseSnapshot.measure(baseline + [pulse(60,65),pulse(61,66)], at: now).deltaBPM == nil, "one burst cannot simulate coverage")
check(PulseSnapshot.measure(baseline + [pulse(301,65),pulse(510,69)], at: now).deltaBPM == nil, "stale pulse remains observationally unavailable")
check(PulseSnapshot.measure(recent, at: now).deltaBPM == nil && PulseSnapshot.measure([], at: now).ageSeconds == nil, "absent baseline and empty readings remain missing")
let oldNight = Data(#"{"id":"3B9DD322-F7F1-4F7A-BB5A-014E0E8B61F2","block":0,"arm":"Fixed","earliest":1,"latest":2,"allowance":0,"closed":true}"#.utf8)
let legacy = try JSONDecoder().decode(Night.self, from: oldNight)
check(legacy.windowID == nil && legacy.closed, "previous trial data readable")
let oldWindow = Data(#"{"id":"3B9DD322-F7F1-4F7A-BB5A-014E0E8B61F2","start":420,"end":435,"minimum":480}"#.utf8)
let migratedWindow = try JSONDecoder().decode(WakeWindow.self, from: oldWindow)
check(migratedWindow.id == legacy.id && migratedWindow.start == 420 && migratedWindow.end == 435, "retain saved window identity and bounds across upgrade")
let presets = [WakeWindow(start: 420, end: 435), WakeWindow(start: 620, end: 645)]
let savedPresets = try JSONDecoder().decode([WakeWindow].self, from: JSONEncoder().encode(presets))
check(savedPresets == presets && presets[0].id != presets[1].id, "saved windows retain independent settings and identities")
let notReady: [HealthConnection] = [.needsConnection, .unavailable("locked"),
                                    .readings(sleep: false, heart: false),
                                    .readings(sleep: true, heart: false),
                                    .readings(sleep: false, heart: true)]
for state in notReady {
    check(!state.canArm && !state.allowsSwitch(isOn: false, anotherAlarmActive: false), "unverified access blocks activation")
    check(state.allowsSwitch(isOn: true, anotherAlarmActive: true), "an existing window can always be turned off")
}
let ready = HealthConnection.readings(sleep: true, heart: true)
check(ready.canArm && ready.allowsSwitch(isOn: false, anotherAlarmActive: false), "both data sources enable first window")
check(!ready.allowsSwitch(isOn: false, anotherAlarmActive: true), "readiness cannot replace an active alarm")
let lastEpisode = [band(3600,4000,"REM"), band(4100,4300,"Core"), band(4300,4400,"Awake")]
check(RecordedSleepDay.latest(in: [band(-7500,-7300,"Core")] + lastEpisode + [band(8500,8550,"Awake")])?.bands == lastEpisode,
      "preview shows latest sleep episode and preserves gaps")
check(RecordedSleepDay.latest(in: []) == nil && RecordedSleepDay.latest(in: [band(-20,0,"Awake")]) == nil,
      "no fabricated preview for an empty or awake-only record")
let confirmation = now.addingTimeInterval(-60)
check(HealthConnection.checked(sleep: false, heart: true, confirmedAt: confirmation, now: now) == .firstNight, "confirmed first night can arm without a sleep record")
check(HealthConnection.firstNight.canArm, "deadline-only first night allows the window switch")
check(!HealthConnection.checked(sleep: false, heart: false, confirmedAt: confirmation, now: now).canArm, "first night still requires readable heart data")
check(!HealthConnection.checked(sleep: false, heart: true, confirmedAt: nil, now: now).canArm, "missing Sleep confirmation keeps a new installation blocked")
check(!HealthConnection.checked(sleep: false, heart: true, confirmedAt: now.addingTimeInterval(-86400), now: now).canArm, "confirmation expires after one day")
let noSleepRecord = HealthConnection.checked(sleep: false, heart: true, confirmedAt: nil, now: now)
check(noSleepRecord.accessSwitchOn(bothGrantsKnown: false, sleepConfirmedByUser: true) && !noSleepRecord.canArm, "saved Sleep confirmation survives the first-night setup expiring without arming an alarm")
check(!noSleepRecord.accessSwitchOn(bothGrantsKnown: false, sleepConfirmedByUser: false), "an empty sleep store with no confirmation cannot show connected")
check(!HealthConnection.readings(sleep: false, heart: false).accessSwitchOn(bothGrantsKnown: false, sleepConfirmedByUser: true), "missing heart access overrides a previous Sleep confirmation")
check(noSleepRecord.accessSwitchOn(bothGrantsKnown: true, sleepConfirmedByUser: false), "HealthKit evidence can establish access before the first sleep sample")
check(!HealthConnection.checked(sleep: false, heart: true, confirmedAt: now.addingTimeInterval(1), now: now).canArm, "future confirmation is invalid")
let setupNight = Night.firstNight(window: presets[0], earliest: now, latest: now.addingTimeInterval(600), armedAt: now, battery: nil)
check(setupNight.windowID == presets[0].id && setupNight.diagnostic == Night.firstNightName && setupNight.block == -1, "first night is attached to the selected window outside the trial")
check(Trigger.decide(setupNight, at: now.addingTimeInterval(599), core: true) == nil && Trigger.decide(setupNight, at: setupNight.latest, core: false) == .deadline, "first night alerts exactly at the deadline without sleep-stage input")
let scoreBands = [band(0, 60, "Awake"), band(60, 10860, "Core"), band(10860, 12060, "Awake"),
                  band(12060, 22860, "REM"), band(22860, 23500, "Awake")]
let report = SleepScore(episode: scoreBands, goalMinutes: 480)
check(report?.durationPoints == 53 && report?.continuityPoints == 28 && report?.total == 81, "six hours of eight, 20 minutes awake")
check(report?.awakeSeconds == 1200, "ignore awake time before onset and after last sleep")
check(SleepScore(episode: scoreBands, goalMinutes: 360)?.total == 98, "personal sleep goal updates only duration")
check(SleepScore(episode: [band(0, 7200, "Deep")], goalMinutes: 480) == nil, "short recording has no score")
check(SleepScore(episode: [band(0, 7200, "Core"), band(10800, 18000, "Deep")], goalMinutes: 480) == nil, "missing observations cannot earn continuity points")
check(SleepScore(episode: [], goalMinutes: 480) == nil, "empty episode never gets a score")
check(SleepScore(episode: [band(0, 36000, "Core")], goalMinutes: 480)?.total == 100, "duration caps at goal")
// A day includes an overnight episode by wake date, even across the December boundary.
let dec1 = cal.date(from: DateComponents(year: 2026, month: 12, day: 1))!
let day1 = ResultsPeriod.day.interval(at: dec1, calendar: cal)
func decemberBand(_ start: Int, _ end: Int, _ stage: String) -> SleepBand {
    SleepBand(start: dec1.addingTimeInterval(Double(start) * 3600),
              end: dec1.addingTimeInterval(Double(end) * 3600), stage: stage)
}
let recorded = [decemberBand(-2, 3, "Core"), decemberBand(3, 4, "Awake"), decemberBand(4, 7, "REM"),
                decemberBand(13, 14, "Core"), decemberBand(22, 31, "Core")]
let dayRows = RecordedSleepDay.mainSleeps(in: recorded, wakingIn: day1, keepBands: true, calendar: cal)
check(dayRows.count == 1 && dayRows[0].secondsAsleep == 8 * 3600 && dayRows[0].bands.count == 3, "wake-date includes preceding month, ignores nap and awake time")
let preview = RecordedSleepDay.latest(in: Array(recorded.dropLast()), calendar: cal)
check(preview?.id == day1.start && preview?.bands == dayRows.first?.bands, "a later nap on the same day cannot displace the night's preview")
let nextPreview = RecordedSleepDay.latest(in: recorded, calendar: cal)
check(nextPreview?.secondsAsleep == 9 * 3600 && nextPreview?.id == cal.date(byAdding: .day, value: 1, to: day1.start), "new overnight sleep advances the preview to its wake date")
check(dayRows.first?.stageSeconds == ["Core": 5*3600, "Awake": 3600, "REM": 3*3600], "range totals retain each stage and keep awake out of sleep time")
let monthRows = RecordedSleepDay.mainSleeps(in: recorded, wakingIn: ResultsPeriod.month.interval(at: dec1, calendar: cal), keepBands: false, calendar: cal)
check(monthRows.count == 2 && monthRows.allSatisfy { $0.bands.isEmpty }, "period summaries retain only recorded days and duration")
check(RecordedSleepDay.mainSleeps(in: [decemberBand(1, 2, "Awake")], wakingIn: day1, keepBands: false, calendar: cal).isEmpty, "awake-only day has no fabricated sleep")
let dst = cal.date(from: DateComponents(year: 2026, month: 3, day: 8))!
check(ResultsPeriod.day.interval(at: dst, calendar: cal).duration == 23 * 3600, "spring-forward day uses the local calendar")
for scale in ResultsPeriod.allCases {
    let current = scale.interval(at: dec1, calendar: cal)
    let previous = scale.move(from: dec1, by: -1, now: dec1, calendar: cal)
    check(scale.interval(at: previous, calendar: cal).end == current.start, "previous " + scale.rawValue + " meets period boundary")
    check(scale.move(from: previous, by: 1, now: dec1, calendar: cal) == dec1, "next " + scale.rawValue + " reverses a page")
    check(scale.move(from: dec1, by: 1, now: dec1, calendar: cal) == dec1, "no future " + scale.rawValue)
}
// Replay what the alarm knew at each decision, including a window spanning midnight.
let opening = ISO8601DateFormatter().date(from: "2026-12-11T07:45:00Z")!
let closing = opening.addingTimeInterval(5400)
var trialNight = Night(block: 0, arm: .adaptive, earliest: opening, latest: closing, allowance: 10)
let allowed = closing.addingTimeInterval(-600)
check(trialNight.earlyWakeStart == allowed, "90-minute window with only the last 10 eligible")
var decision = WakeDecisionLog(scheduledStart: closing.addingTimeInterval(-1680), startedAt: closing.addingTimeInterval(-1678))
decision.observe(.core, at: allowed.addingTimeInterval(-45), for: trialNight)
check(decision.coreBeforeEligibility == allowed.addingTimeInterval(-45) && decision.eligibleChecks == 0, "pre-allowance Core recorded outside eligible checks")
decision.observe(.stale, at: allowed, for: trialNight)
decision.observe(.deep, at: allowed.addingTimeInterval(10), for: trialNight)
let earlyTap = closing.addingTimeInterval(-540)
let fresh = StageEstimate.latest(in: [SleepBand(start: earlyTap.addingTimeInterval(-35), end: earlyTap, stage: "Core")], lastSampleEnd: earlyTap)!
let observedSignal = fresh.signal(at: earlyTap)
decision.observe(observedSignal, at: earlyTap, for: trialNight)
check(Trigger.decide(trialNight, at: earlyTap, core: observedSignal == .core) == .core, "overnight replay actually takes the early branch")
decision.triggerStageEnd = fresh.end
trialNight.fired = earlyTap
trialNight.reason = Trigger.core.rawValue
trialNight.decisionLog = decision
check(decision.eligibleChecks == 3 && decision.firstEligibleCheck == allowed && decision.signals == [.stale, .deep, .core], "only eligible observations contribute to the reason")
check(abs(trialNight.positionInWindow! - 0.9) < 0.00001 && trialNight.wakeExplanation.contains("Core sleep"), "early tap placed 90 percent through entire overnight window")
let roundTrip = try! JSONDecoder().decode(Night.self, from: JSONEncoder().encode(trialNight))
check(roundTrip.decisionLog?.triggerStageEnd == earlyTap && roundTrip.decisionLog?.signals == decision.signals, "decision evidence survives relaunch")
var held = trialNight
held.fired = nil
held.reason = nil
var missedCore = WakeDecisionLog(startedAt: opening)
for signal in [WakeSignal.waiting, .empty, .stale] { missedCore.observe(signal, at: allowed, for: held) }
missedCore.observe(.core, at: closing, for: held)
check(!missedCore.signals.contains(.core) && missedCore.eligibleChecks == 3, "deadline and retrospective stages cannot change the eligible history")
check(Trigger.decide(held, at: closing, core: true) == .deadline, "deadline takes priority even if a fresh stage arrives exactly then")
held.fired = closing.addingTimeInterval(13)
held.reason = Trigger.deadline.rawValue
held.decisionLog = missedCore
check(held.positionInWindow! > 1 && held.wakeExplanation.contains("too old"), "late request retains signed timing and stale evidence")
for (signals, words): (Set<WakeSignal>, String) in [([.waiting], "no stage update"), ([.waiting, .empty], "returned no"), ([.waiting, .failed], "query failed"), ([.rem, .shortCore], "No eligible check")] {
    held.decisionLog?.signals = signals
    check(held.wakeExplanation.contains(words), "deadline explanation for " + words)
}
held.decisionLog?.pausedAtDeadline = true
check(held.wakeExplanation.contains("paused"), "paused at deadline distinguished from a past pause")
held.decisionLog?.signals = [.core]
check(held.wakeExplanation.contains("recorded no early tap"), "a qualifying check without an early tap is flagged")
held.decisionLog?.signals = [.waiting]
held.decisionLog?.startedAt = closing.addingTimeInterval(4)
check(held.wakeExplanation.contains("started monitoring"), "late runtime identified before interpreting absent data")
held.decisionLog = nil
let olderDeadline = try JSONDecoder().decode(Night.self, from: JSONEncoder().encode(held))
check(olderDeadline.decisionLog == nil && olderDeadline.wakeExplanation.contains("older build"), "older deadline never acquires invented samples")
var zero = Night(block: 2, arm: .adaptive, earliest: opening, latest: closing, allowance: 0)
zero.fired = closing; zero.reason = Trigger.deadline.rawValue
check(zero.earlyWakeStart == nil && zero.wakeExplanation.contains("zero minutes"), "learned zero allowance differs from missing stages")
var cancelled = trialNight
cancelled.fired = nil; cancelled.reason = "Switched off"; cancelled.closed = true
check(cancelled.positionInWindow == nil && cancelled.wakeExplanation == "Switched off", "cancelled night has no wake marker")
var unexplained = trialNight
unexplained.reason = nil
var first = setupNight
first.fired = first.latest; first.reason = Trigger.deadline.rawValue
var fixed = Night(block: 0, arm: .fixed, earliest: opening, latest: closing, allowance: 10)
fixed.fired = closing; fixed.reason = Trigger.deadline.rawValue
var benchmark = Night(block: 0, arm: .benchmark, earliest: opening, latest: closing, allowance: 10)
benchmark.fired = earlyTap
let counts = Trial.AdaptiveTiming([first, fixed, benchmark, roundTrip, held, zero, cancelled, unexplained])
check(counts.early == 1 && counts.deadline == 2 && counts.deadlineWithoutAllowance == 1 && counts.closedWithoutAlert == 1 && counts.otherAlerts == 1, "only actual Adaptive alerts classify as early or deadline")
var pending = Night(block: 0, arm: .adaptive, earliest: opening, latest: closing, allowance: 10)
pending.decisionLog = WakeDecisionLog(scheduledStart: opening)
check(Trial.AdaptiveTiming([pending], at: closing).overdueWithoutAlert == 0 &&
      Trial.AdaptiveTiming([pending], at: closing.addingTimeInterval(61)).overdueWithoutAlert == 1, "a scheduled session with no alert is visible after the grace period")
check(first.wakeExplanation.contains("First night") && fixed.wakeExplanation.contains("Fixed") && benchmark.wakeExplanation.contains("entered by you"), "benchmark and presets attributed individually")
check(StageEstimate.latest(in: [band(-29,0,"Core")], lastSampleEnd: now)?.signal(at: now) == .shortCore, "short Core shown distinctly")
check(StageEstimate.latest(in: [band(-30,0,"REM")], lastSampleEnd: now)?.signal(at: now) == .rem, "fresh REM shown distinctly")
print("Passed " + String(count) + " checks.")
