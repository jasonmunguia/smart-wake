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

    // Input is the ordered, nonoverlapping stage timeline. An hour-long
    // gap separates episodes, consistent with the observed-sleep summary.
    static func latestEpisode(in timeline: [Self]) -> [Self] {
        guard let lastSleep = timeline.lastIndex(where: { ["Deep", "Core", "REM"].contains($0.stage) }) else { return [] }
        var first = lastSleep
        while first > 0, timeline[first].start.timeIntervalSince(timeline[first-1].end) < 3600 { first -= 1 }
        var last = lastSleep
        while last + 1 < timeline.count, timeline[last+1].start.timeIntervalSince(timeline[last].end) < 3600 { last += 1 }
        return Array(timeline[first...last])
    }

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
    var usable: Bool {
        guard healthWasPaused != true, let fired, let ratedAt, grogginess != nil, wokeToAssignedAlarm == true else { return false }
        return fired >= earliest && fired <= latest.addingTimeInterval(10)
            && (0...1800).contains(ratedAt.timeIntervalSince(fired))
    }
}

struct Trial {
    // Keep two minutes of the 30-minute smart alarm session for delivering the deadline alert.
    static let liveMinutes = 28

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
    func permitsEarlyWake(at now: Date) -> Bool {
        core && (0...30).contains(now.timeIntervalSince(end))
    }

    static func latest(in clean: [SleepBand], lastSampleEnd: Date?) -> Self? {
        guard let band = clean.last, band.end == lastSampleEnd else { return nil }
        return Self(core: band.stage == "Core" && band.end.timeIntervalSince(band.start) >= 30, end: band.end)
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
        guard !healthDataPaused, night.arm == .adaptive, night.allowance > 0, core,
              night.latest.timeIntervalSince(now) <= Double(night.allowance)*60 else { return nil }
        return .core
    }
}
