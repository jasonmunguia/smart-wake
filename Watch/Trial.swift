import Foundation

enum Arm: String, CaseIterable, Codable {
    case adaptive = "Adaptive", fixed = "Fixed", benchmark = "AutoSleep"
}

struct WakeWindow: Identifiable, Codable, Equatable {
    var id = UUID()
    var start: Int
    var end: Int

    static let maximumMinutes = 90
    var minutes: Int { (end - start + 1440) % 1440 }

    mutating func turn(by delta: Int, earliest: Bool) {
        func wrapped(_ minute: Int) -> Int { (minute % 1440 + 1440) % 1440 }
        let width = min(Self.maximumMinutes, max(1, minutes + (earliest ? -delta : delta)))
        if earliest {
            start = wrapped(start + delta)
            end = wrapped(start + width)
        } else {
            end = wrapped(end + delta)
            start = wrapped(end - width)
        }
    }
}

enum HealthConnection: Equatable {
    case needsConnection, firstNight
    case readings(sleep: Bool, heart: Bool)
    case unavailable(String)

    static func checked(sleep: Bool, heart: Bool, confirmedAt: Date?, now: Date, bothGrantsKnown: Bool = false) -> Self {
        if bothGrantsKnown && (!heart || !sleep) { return .firstNight }
        if heart, let confirmedAt, (0..<86400).contains(now.timeIntervalSince(confirmedAt)) { return .firstNight }
        return .readings(sleep: sleep, heart: heart)
    }

    var canArm: Bool { self == .firstNight || self == .readings(sleep: true, heart: true) }

    func accessSwitchOn(bothGrantsKnown: Bool, sleepConfirmedByUser: Bool) -> Bool {
        canArm || bothGrantsKnown || (self == .readings(sleep: false, heart: true) && sleepConfirmedByUser)
    }

    func allowsSwitch(isOn: Bool, anotherAlarmActive: Bool) -> Bool {
        isOn || (canArm && !anotherAlarmActive)
    }
}

struct SleepBand: Equatable, Identifiable {
    let start: Date
    let end: Date
    let stage: String
    var id: Date { start }

    // Merge duplicates and leave gaps wherever sources disagree.
    static func timeline(_ samples: [Self], from start: Date, to end: Date) -> [Self] {
        guard start < end else { return [] }
        var changes: [Date: [String: Int]] = [:]
        for sample in samples {
            let a = max(start, sample.start), b = min(end, sample.end)
            guard a < b else { continue }
            changes[a, default: [:]][sample.stage, default: 0] += 1
            changes[b, default: [:]][sample.stage, default: 0] -= 1
        }
        var active: [String: Int] = [:]
        var result: [Self] = []
        var previous = start
        for date in changes.keys.sorted() {
            if previous < date, active.count == 1, let stage = active.keys.first {
                var lower = previous
                if let last = result.last, last.end == previous, last.stage == stage {
                    lower = result.removeLast().start
                }
                result.append(Self(start: lower, end: date, stage: stage))
            }
            for (stage, delta) in changes[date] ?? [:] {
                active[stage, default: 0] += delta
                if active[stage] == 0 { active.removeValue(forKey: stage) }
            }
            previous = date
        }
        return result
    }
}

enum ResultsPeriod: String, CaseIterable {
    case day = "Day", week = "Week", month = "Month", year = "Year"

    var component: Calendar.Component {
        switch self {
        case .day: return .day
        case .week: return .weekOfYear
        case .month: return .month
        case .year: return .year
        }
    }

    func interval(at date: Date, calendar: Calendar = .current) -> DateInterval {
        calendar.dateInterval(of: component, for: date)!
    }

    func move(from date: Date, by step: Int, now: Date, calendar: Calendar = .current) -> Date {
        let page = calendar.date(byAdding: component, value: step, to: date) ?? date
        return interval(at: page, calendar: calendar).start >= interval(at: now, calendar: calendar).start ? now : page
    }
}

struct RecordedSleepDay: Identifiable {
    let id: Date
    let secondsAsleep: TimeInterval
    let stageSeconds: [String: TimeInterval]
    let bands: [SleepBand]

    static func latest(in timeline: [SleepBand], calendar: Calendar = .current) -> Self? {
        guard let wake = timeline.last(where: { $0.stage != "Awake" })?.end else { return nil }
        let day = ResultsPeriod.day.interval(at: wake, calendar: calendar)
        return mainSleeps(in: timeline, wakingIn: day, keepBands: true, calendar: calendar).first
    }

    // Assign a whole episode to the local day it ended. Keep the longest sleep
    // on that wake date so naps cannot replace or inflate the main sleep.
    static func mainSleeps(in timeline: [SleepBand], wakingIn interval: DateInterval,
                           keepBands: Bool, calendar: Calendar = .current) -> [Self] {
        var days: [Date: Self] = [:]
        var episode: [SleepBand] = []
        func record() {
            guard let wake = episode.last(where: { $0.stage != "Awake" })?.end,
                  wake >= interval.start, wake < interval.end else { return }
            var totals: [String: TimeInterval] = [:]
            for band in episode {
                totals[band.stage, default: 0] += band.end.timeIntervalSince(band.start)
            }
            let seconds = (totals["REM"] ?? 0) + (totals["Core"] ?? 0) + (totals["Deep"] ?? 0)
            let day = calendar.startOfDay(for: wake)
            guard seconds > 0, seconds > (days[day]?.secondsAsleep ?? 0) else { return }
            days[day] = Self(id: day, secondsAsleep: seconds, stageSeconds: totals, bands: keepBands ? episode : [])
        }
        for band in timeline {
            if let last = episode.last, band.start.timeIntervalSince(last.end) >= 3600 {
                record()
                episode.removeAll(keepingCapacity: true)
            }
            episode.append(band)
        }
        record()
        return days.values.sorted { $0.id < $1.id }
    }
}

/// A personal goal and continuity summary of one reconciled Apple Watch sleep episode.
struct SleepScore {
    static let defaultGoalMinutes = 480
    let asleepSeconds: Double
    let awakeSeconds: Double
    let durationPoints: Int
    let continuityPoints: Int
    var total: Int { durationPoints + continuityPoints }

    init?(episode: [SleepBand], goalMinutes: Int) {
        // Score only the recorded interval from first to last staged sleep. Awake
        // before sleep onset or after the final awakening is outside the episode.
        let stages: Set<String> = ["Core", "REM", "Deep"]
        guard goalMinutes > 0, let first = episode.firstIndex(where: { stages.contains($0.stage) }),
              let last = episode.lastIndex(where: { stages.contains($0.stage) }) else { return nil }
        let span = episode[last].end.timeIntervalSince(episode[first].start)
        var asleep = 0.0, awake = 0.0
        for band in episode[first...last] {
            let seconds = band.end.timeIntervalSince(band.start)
            if stages.contains(band.stage) { asleep += seconds }
            if band.stage == "Awake" { awake += seconds }
        }
        let recorded = asleep + awake
        guard span >= 3 * 3600, recorded >= 0.9 * span else { return nil }
        asleepSeconds = asleep
        awakeSeconds = awake
        durationPoints = Int((70 * min(1, asleep / (Double(goalMinutes) * 60))).rounded())
        continuityPoints = Int((30 * asleep / recorded).rounded())
    }
}

struct WristStageReading: Codable {
    let end: Date
    let delivered: Date
    let stage: String
    let score: Double
    let motionCoverage: Double
    let pulseAge: Double?
    let modelVersion: Int
}

// These are observations at decision time. Sleep stages that arrive after the
// alarm belong to the sleep chart and cannot explain an earlier decision.
enum WakeSignal: String, Codable, CaseIterable {
    case waiting, empty, ambiguous, stale, awake, rem, deep, shortCore, other, core, failed, paused

    var label: String {
        switch self {
        case .waiting: "Awaiting first stage update"
        case .empty: "No Apple Watch stages available"
        case .ambiguous: "Latest stage could not be resolved"
        case .stale: "Stage outside the 30-second freshness limit"
        case .awake: "Fresh Awake"
        case .rem: "Fresh REM"
        case .deep: "Fresh Deep"
        case .shortCore: "Core lasted under 30 seconds"
        case .other: "No specific eligible stage"
        case .core: "Fresh Core for at least 30 seconds"
        case .failed: "Stage query failed"
        case .paused: "Health data paused"
        }
    }
}

struct WakeDecisionLog: Codable {
    var scheduledStart: Date?
    var startedAt: Date?
    var firstEligibleCheck: Date?
    var eligibleChecks = 0
    var signals: Set<WakeSignal> = []
    var coreBeforeEligibility: Date?
    var triggerStageEnd: Date?
    var pausedAtDeadline: Bool?

    mutating func observe(_ signal: WakeSignal, at now: Date, for night: Night) {
        guard let start = night.earlyWakeStart, now >= night.earliest, now < night.latest else { return }
        if now < start {
            if signal == .core { coreBeforeEligibility = now }
            return
        }
        if firstEligibleCheck == nil { firstEligibleCheck = now }
        eligibleChecks += 1
        signals.insert(signal)
    }
}

struct Night: Identifiable, Codable {
    var id = UUID()
    let block: Int
    let arm: Arm
    let earliest: Date
    let latest: Date
    let allowance: Int
    var windowID: UUID?
    var armedAt: Date?
    var protectedMinutes: Int? // Retained for historical records from the duration-gated trial.
    var estimatedOnset: Date?
    var observedSleepMinutes: Int?
    var batteryStart: Int?
    var batteryEnd: Int?
    var batteryEndAt: Date?
    var stageReads: Int?
    var freshestStageSeconds: Double?
    var stageError: String?
    var healthWasPaused: Bool?
    var pulseAtAlarm: PulseSnapshot?
    var wristStageReadings: [WristStageReading]?
    var wristExpectedIntervals: Int?
    var wristIssue: String?
    var decisionLog: WakeDecisionLog?
    var chimeStarted: Bool?
    var soundNotificationRequested: Bool?
    var diagnostic: String?
    var fired: Date?
    var reason: String?
    var closed = false
    var wokeToAssignedAlarm: Bool?
    var grogginess: Int?
    var ratedAt: Date?
    var afternoon: Int?
    var reactionMS: Int?
    var reactionAt: Date?
    var isLegacyBatteryBaseline: Bool { diagnostic == "Battery baseline" }
    static let firstNightName = "First night"
    static func firstNight(window: WakeWindow, earliest: Date, latest: Date, armedAt: Date, battery: Int?) -> Self {
        Self(block: -1, arm: .fixed, earliest: earliest, latest: latest, allowance: 0, windowID: window.id,
             armedAt: armedAt, batteryStart: battery, diagnostic: firstNightName)
    }

    var earlyMinutes: Double? { fired.map { max(0, latest.timeIntervalSince($0) / 60) } }
    var earlyWakeStart: Date? {
        guard arm == .adaptive, allowance > 0 else { return nil }
        return max(earliest, latest.addingTimeInterval(-Double(allowance) * 60))
    }
    var positionInWindow: Double? {
        guard let fired, latest > earliest else { return nil }
        return fired.timeIntervalSince(earliest) / latest.timeIntervalSince(earliest)
    }
    func isOverdueWithoutAlert(at now: Date) -> Bool {
        arm != .benchmark && !closed && fired == nil && now.timeIntervalSince(latest) > Trial.deadlineGraceSeconds
    }

    var wakeExplanation: String {
        guard fired != nil else {
            if let reason { return reason }
            if arm == .benchmark { return "Waiting for your AutoSleep wake time." }
            if isOverdueWithoutAlert(at: Date()) {
                if decisionLog?.scheduledStart != nil && decisionLog?.startedAt == nil {
                    return "Monitoring was scheduled. The deadline passed without a recorded start or tap."
                }
                return "The deadline passed without a recorded tap."
            }
            return "No alert time recorded."
        }
        if arm == .benchmark { return "AutoSleep wake time entered by you." }
        if reason == Trigger.core.rawValue { return "Apple Watch reported at least 30 seconds of recent Core sleep while an early tap was allowed." }
        guard reason == Trigger.deadline.rawValue else { return reason ?? "Trigger reason was not recorded." }
        if diagnostic == Self.firstNightName { return "First night always taps at the latest time." }
        if diagnostic?.hasSuffix("-minute test") == true { return "The daytime test taps at its preset deadline." }
        if arm == .fixed { return "Fixed was assigned to tap at the latest time for comparison." }
        guard earlyWakeStart != nil else { return "The trial allowed zero minutes of early waking on this night." }
        guard let log = decisionLog else { return "Deadline fallback. This older build did not record the decision checks." }
        if log.signals.contains(.core) { return "A qualifying Core check was recorded before the deadline. The watch recorded no early tap." }
        if let start = log.startedAt, start >= latest { return "The watch started monitoring at or after the deadline." }
        if log.pausedAtDeadline == true { return "Health data was paused when the deadline arrived." }
        guard log.eligibleChecks > 0 else { return "No decision check was recorded before the deadline during the eligible interval." }
        if log.signals == [.waiting] { return "The watch received no stage update in time for an early tap." }
        if log.signals.subtracting([.waiting]) == [.empty] { return "Apple Health returned no Watch stages in time for an early tap." }
        if log.signals.subtracting([.waiting, .empty]) == [.failed] { return "The stage query failed and no qualifying reading reached the alarm." }
        if log.signals.subtracting([.waiting, .empty]) == [.stale] { return "The available stages were too old to trigger an early tap." }
        return "No eligible check found 30 seconds of fresh Core before the deadline."
    }
    var usable: Bool {
        guard healthWasPaused != true, let fired, let ratedAt, grogginess != nil, wokeToAssignedAlarm == true else { return false }
        return fired >= earliest && fired <= latest.addingTimeInterval(10)
            && (0...1800).contains(ratedAt.timeIntervalSince(fired))
    }
}

struct Trial {
    // Keep two minutes of the 30-minute smart alarm session for delivering the deadline alert.
    static let liveMinutes = 28
    static let deadlineGraceSeconds: TimeInterval = 60

    struct AdaptiveTiming {
        var early = 0
        var deadline = 0
        var deadlineWithoutAllowance = 0
        var otherAlerts = 0
        var closedWithoutAlert = 0
        var overdueWithoutAlert = 0

        init(_ nights: [Night], at now: Date = Date()) {
            for night in nights where night.arm == .adaptive && night.diagnostic == nil {
                guard let fired = night.fired else {
                    if night.closed { closedWithoutAlert += 1 }
                    else if night.isOverdueWithoutAlert(at: now) { overdueWithoutAlert += 1 }
                    continue
                }
                if night.reason == Trigger.core.rawValue && fired >= night.earliest && fired < night.latest { early += 1 }
                else if night.reason == Trigger.deadline.rawValue && fired >= night.latest {
                    deadline += 1
                    if night.earlyWakeStart == nil { deadlineWithoutAllowance += 1 }
                }
                else { otherAlerts += 1 }
            }
        }
    }

    static func monitoringStart(earliest: Date, latest: Date) -> Date {
        max(earliest, latest.addingTimeInterval(-Double(liveMinutes * 60)))
    }

    static func bounds(from start: Int, to end: Int, now: Date, calendar: Calendar = .current) -> (Date, Date)? {
        guard (0..<1440).contains(start), (0..<1440).contains(end),
              (1...WakeWindow.maximumMinutes).contains((end - start + 1440) % 1440),
              let earliest = calendar.nextDate(after: now, matching: DateComponents(hour: start/60, minute: start%60, second: 0), matchingPolicy: .strict),
              let latest = calendar.nextDate(after: earliest, matching: DateComponents(hour: end/60, minute: end%60, second: 0), matchingPolicy: .strict),
              latest.timeIntervalSince(earliest) <= Double(WakeWindow.maximumMinutes*60), latest.timeIntervalSince(now) < 36*3600 else { return nil }
        return (earliest, latest)
    }

    static func next(_ nights: [Night]) -> (Int, [Arm]) {
        let block = nights.count / 3
        let used = nights.filter { $0.block == block }.map(\.arm)
        return (block, Arm.allCases.filter { !used.contains($0) })
    }

    // Keep adaptive deadline nights in the comparison. Selecting only early
    // triggers would condition the result on what the policy happened to do.
    static func pairedNights(_ nights: [Night], against comparator: Arm = .fixed) -> [(Night, Night)] {
        let blocks = Dictionary(grouping: nights, by: \.block)
        return blocks.keys.sorted().compactMap { key in
            guard let block = blocks[key] else { return nil }
            guard let a = block.first(where: { $0.arm == .adaptive && $0.usable }),
                  let f = block.first(where: { $0.arm == comparator && $0.usable }) else { return nil }
            return (a, f)
        }
    }

    static func comparisons(_ nights: [Night], against comparator: Arm = .fixed) -> [Double] {
        pairedNights(nights, against: comparator).compactMap { a, f in
            guard let ag = a.grogginess, let fg = f.grogginess else { return nil }
            return Double(fg - ag)
        }
    }

    static func allowance(_ nights: [Night], window: Int) -> Int {
        let pairs = comparisons(nights)
        guard pairs.count >= 3 else { return min(10, window) }
        let matched = pairedNights(nights)
        let daytime = matched.compactMap { a, f -> Double? in
            guard let adaptive = a.afternoon, let fixed = f.afternoon else { return nil }
            return Double(adaptive - fixed)
        }
        let daytimeWorse = daytime.count >= 3 && daytime.reduce(0,+) >= Double(daytime.count)
        let probe = next(nights).0.isMultiple(of: 4) ? min(5, window) : 0
        if daytimeWorse { return probe }
        let early = matched.filter { ($0.0.earlyMinutes ?? 0) >= 1 }
        guard early.count >= 3 else { return min(10, window) }
        guard pairs.reduce(0,+) >= Double(pairs.count),
              pairs.filter({ $0 >= 1 }).count * 3 >= pairs.count * 2 else { return probe }
        // Extend only beyond leads that repeatedly worked, with both outcomes recorded.
        let supported = early.compactMap { a, f -> Double? in
            guard let ag = a.grogginess, let fg = f.grogginess, ag < fg,
                  let ad = a.afternoon, let fd = f.afternoon, ad <= fd else { return nil }
            return a.earlyMinutes
        }.sorted()
        guard supported.count >= 3 else { return min(10, window) }
        return min(window, max(10, Int(supported[(supported.count - 1)/2]) + 5))
    }
}

// Compare native watch readings available before the alert to the same night's baseline.
// Passive samples can be sparse. Missing coverage yields a missing feature.
struct PulseSnapshot: Codable {
    let ageSeconds: Double?
    let deltaBPM: Double?

    static func measure(_ samples: [(Date, Double)], at now: Date) -> Self {
        var minutes: [Int: [Double]] = [:]
        var freshest: Double?
        for (date, bpm) in samples where bpm.isFinite && bpm > 0 {
            let age = now.timeIntervalSince(date)
            guard (0..<5400).contains(age) else { continue }
            freshest = min(freshest ?? age, age)
            minutes[Int(age / 60), default: []].append(bpm)
        }
        func median(_ values: [Double]) -> Double {
            let sorted = values.sorted()
            return (sorted[(sorted.count - 1)/2] + sorted[sorted.count/2]) / 2
        }
        let recent = minutes.filter { $0.key < 15 }.values.map(median)
        let baseline = minutes.filter { $0.key >= 15 }.values.map(median)
        guard let freshest, freshest <= 300, recent.count >= 2, baseline.count >= 3 else {
            return Self(ageSeconds: freshest, deltaBPM: nil)
        }
        return Self(ageSeconds: freshest, deltaBPM: median(recent) - median(baseline))
    }
}

struct StageEstimate {
    let core: Bool
    let end: Date
    var stage: String?
    func permitsEarlyWake(at now: Date) -> Bool {
        signal(at: now) == .core
    }

    func signal(at now: Date) -> WakeSignal {
        guard (0...30).contains(now.timeIntervalSince(end)) else { return .stale }
        if core { return .core }
        switch stage {
        case "Awake": return .awake
        case "REM": return .rem
        case "Deep": return .deep
        case "Core": return .shortCore
        default: return .other
        }
    }

    static func latest(in clean: [SleepBand], lastSampleEnd: Date?) -> Self? {
        guard let band = clean.last, band.end == lastSampleEnd else { return nil }
        return Self(core: band.stage == "Core" && band.end.timeIntervalSince(band.start) >= 30, end: band.end, stage: band.stage)
    }
}

// Count only recorded asleep time in the current episode. Overlapping stages
// count once. A gap of an hour starts a separate episode (prototype rule).
struct SleepEpisode {
    let onset: Date
    let minutes: Int

    static func current(intervals: [DateInterval], since start: Date, at now: Date) -> Self? {
        var onset: Date?
        var end = start
        var seconds: TimeInterval = 0
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            let lower = max(start, interval.start)
            guard interval.end <= now, interval.end > lower else { continue }
            if onset == nil || lower.timeIntervalSince(end) >= 3600 {
                onset = lower
                seconds = 0
            }
            seconds += max(0, interval.end.timeIntervalSince(max(lower, end)))
            end = max(end, interval.end)
        }
        guard let onset, now.timeIntervalSince(end) < 3600 else { return nil }
        return Self(onset: onset, minutes: Int(seconds / 60))
    }
}

enum Trigger: String {
    case core = "Recent Apple Watch Core estimate", deadline = "Deadline"
    static func decide(_ night: Night, at now: Date, core: Bool, healthDataPaused: Bool = false) -> Self? {
        guard !night.closed, night.fired == nil, night.arm != .benchmark, now >= night.earliest else { return nil }
        if now >= night.latest { return .deadline }
        guard !healthDataPaused, core, let start = night.earlyWakeStart, now >= start else { return nil }
        return .core
    }
}
