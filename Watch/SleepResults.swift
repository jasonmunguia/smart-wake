import Charts
import SwiftUI

struct Results: View {
    @ObservedObject private var alarm = Alarm.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var scale = ResultsPeriod.day
    @State private var date: Date
    @State private var choosingScale = false
    @State private var days: [RecordedSleepDay] = []
    @State private var loaded: Selection?
    @State private var failed = false

    init(wakeDate: Date) {
        _date = State(initialValue: wakeDate)
    }

    private struct Selection: Equatable {
        let scale: ResultsPeriod
        let interval: DateInterval
    }

    private var selection: Selection { Selection(scale: scale, interval: scale.interval(at: date)) }
    private var active: Selection? { alarm.healthDataPaused || scenePhase != .active ? nil : selection }
    private var isCurrent: Bool { selection.interval.start == scale.interval(at: Date()).start }

    private var periodTitle: String {
        let start = selection.interval.start
        switch scale {
        case .day: return start.formatted(.dateTime.month(.abbreviated).day().year())
        case .week:
            let last = Calendar.current.date(byAdding: .day, value: -1, to: selection.interval.end)!
            return (start..<last).formatted(.interval.month(.abbreviated).day().year())
        case .month: return start.formatted(.dateTime.month(.wide).year())
        case .year: return start.formatted(.dateTime.year())
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 0) {
                    arrow(-1)
                    Button { choosingScale = true } label: {
                        Group {
                            if scale == .day && typeSize.isAccessibilitySize {
                                HStack(spacing: 3) {
                                    Text(selection.interval.start.formatted(.dateTime.month(.abbreviated).day()))
                                        .font(.footnote.bold()).lineLimit(1).minimumScaleFactor(0.8)
                                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.mint)
                                }
                            } else {
                                VStack(spacing: 1) {
                                    HStack(spacing: 3) {
                                        Text(scale.rawValue)
                                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                                    }.font(.caption2).foregroundStyle(.mint)
                                    Text(periodTitle).font(.footnote.bold()).multilineTextAlignment(.center)
                                        .lineLimit(2).minimumScaleFactor(0.8)
                                }
                            }
                        }.frame(maxWidth: .infinity, minHeight: 39)
                    }.accessibilityLabel(scale.rawValue + ", " + periodTitle).accessibilityIdentifier("history-period")
                        .accessibilityHint("Choose Day, Week, Month, or Year")
                    arrow(1).disabled(isCurrent)
                }.buttonStyle(.plain)
                if !isCurrent {
                    Button(scale == .day ? "Back to today" : "Back to this " + scale.rawValue.lowercased()) { date = Date() }
                        .font(.caption2).controlSize(.mini).accessibilityIdentifier("history-current")
                }
                if alarm.healthDataPaused { Text("Sleep data paused").font(.footnote) }
                else if loaded != selection { ProgressView("Loading sleep").font(.caption2) }
                else if failed {
                    Text("Sleep history unavailable.").font(.footnote)
                    if scale == .day && isCurrent { ExampleSleepChart(compact: false) }
                }
                else if scale == .day {
                    if let day = days.first, let first = day.bands.first, let last = day.bands.last {
                        let wake = (alarm.nights + alarm.diagnostics.filter { $0.diagnostic == Night.firstNightName })
                            .compactMap(\.fired).filter { $0 >= first.start && $0 <= last.end.addingTimeInterval(300) }.max()
                        StageChart(bands: day.bands, wake: wake, compact: false)
                    } else {
                        Text("No recorded stages for this day.").font(.footnote)
                        if isCurrent { ExampleSleepChart(compact: false) }
                    }
                } else {
                    if days.isEmpty { Text("No staged sleep recorded in this period.").font(.footnote) }
                    else { SleepTrend(days: days, scale: scale, interval: selection.interval) }
                }
                wakeOutcomes
                NavigationLink { TrialResults() } label: {
                    Label("All alarm history", systemImage: "clock.arrow.circlepath")
                }
            }.padding(.horizontal, 6)
        }
        .navigationTitle("Results").toolbarTitleDisplayMode(.inline)
        .sheet(isPresented: $choosingScale) {
            NavigationStack {
                List(ResultsPeriod.allCases, id: \.self) { period in
                    Button {
                        scale = period
                        choosingScale = false
                    } label: {
                        HStack {
                            Text(period.rawValue)
                            Spacer()
                            if period == scale { Image(systemName: "checkmark").foregroundStyle(.mint) }
                        }
                    }.accessibilityIdentifier("history-" + period.rawValue)
                }.navigationTitle("View by")
            }
        }
        .task(id: active) {
            guard let request = active else { loaded = nil; days = []; return }
            failed = false
            do {
                let history = try await load(request)
                try Task.checkCancellation()
                days = history
            } catch {
                guard !Task.isCancelled else { return }
                days = []
                failed = true
            }
            loaded = request
        }
    }

    private func arrow(_ step: Int) -> some View {
        Button { date = scale.move(from: date, by: step, now: Date()) } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .font(.footnote.weight(.semibold)).frame(width: 35, height: 40).contentShape(Rectangle())
        }
        .accessibilityLabel((step < 0 ? "Previous " : "Next ") + scale.rawValue.lowercased())
        .accessibilityIdentifier(step < 0 ? "history-previous" : "history-next")
    }

    private func load(_ request: Selection) async throws -> [RecordedSleepDay] {
        #if DEBUG && targetEnvironment(simulator)
        if let timeline = ExampleSleepChart.recordedFixture {
            return RecordedSleepDay.mainSleeps(in: timeline, wakingIn: request.interval, keepBands: request.scale == .day)
        }
        #endif
        return try await alarm.sleepHistory(in: request.interval, for: request.scale)
    }

    @ViewBuilder private var wakeOutcomes: some View {
        let interval = selection.interval
        let nights = (alarm.nights + alarm.diagnostics.filter { $0.diagnostic == Night.firstNightName }).filter { night in
            let wake = night.fired ?? night.latest
            return wake >= interval.start && wake < interval.end
        }.sorted { ($0.fired ?? $0.armedAt ?? $0.latest) > ($1.fired ?? $1.armedAt ?? $1.latest) }
        let comparisons = [Arm.fixed, .benchmark].map { ($0, Trial.pairedNights(nights.filter { $0.diagnostic == nil }, against: $0)) }
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            Text("Wake window results").font(.headline).accessibilityIdentifier("wake-outcomes")
            if scale == .day && !nights.isEmpty {
                ForEach(nights) { night in
                    WakeDecisionSummary(night: night)
                    NavigationLink("Decision details") { WakeDecisionDetail(night: night) }
                        .accessibilityIdentifier("wake-decision-details")
                    if night.usable, let rating = night.grogginess { Text("Morning grogginess " + String(rating) + "/10") }
                }
            } else if nights.isEmpty {
                Text("No wake-window alarms recorded in this " + scale.rawValue.lowercased() + ".").foregroundStyle(.secondary)
            } else {
                AdaptiveTimingSummary(nights: nights)
                let times = nights.compactMap(\.earlyMinutes)
                if !times.isEmpty {
                    Text(String(format: "%.0f min early on average", times.reduce(0, +) / Double(times.count)))
                    Text(String(times.count) + (times.count == 1 ? " recorded alarm" : " recorded alarms")).foregroundStyle(.secondary)
                }
                ForEach(comparisons, id: \.0) { other, pairs in
                    if !pairs.isEmpty {
                        let count = Double(pairs.count)
                        let change = pairs.reduce(0.0) { $0 + Double(($1.1.grogginess ?? 0) - ($1.0.grogginess ?? 0)) } / count
                        let minutes = pairs.reduce(0.0) { $0 + ($1.0.earlyMinutes ?? 0) - ($1.1.earlyMinutes ?? 0) } / count
                        Text("Adaptive vs " + other.rawValue).bold()
                        Text(change == 0 ? "Same average grogginess" : String(format: "%.1f points %@ groggy", abs(change), change > 0 ? "less" : "more"))
                        Text(abs(minutes) < 0.5 ? "Same time relative to deadline" : String(format: "%.0f min %@ relative to deadline", abs(minutes), minutes > 0 ? "earlier" : "later"))
                        Text(String(pairs.count) + (pairs.count == 1 ? " rated pair" : " rated pairs")).foregroundStyle(.secondary)
                    }
                }
                if comparisons.allSatisfy({ $0.1.isEmpty }) {
                    let rated = nights.filter(\.usable).count
                    Text(String(rated) + " rated mornings · no matched comparison yet.").foregroundStyle(.secondary)
                }
            }
        }.font(.footnote)
    }

}

struct AdaptiveTimingSummary: View {
    let nights: [Night]
    var body: some View {
        let tally = Trial.AdaptiveTiming(nights)
        VStack(alignment: .leading, spacing: 2) {
            Text("Adaptive timing").font(.headline)
            if tally.early + tally.deadline + tally.otherAlerts == 0 {
                Text("No Adaptive alerts recorded.")
            } else {
                Text("Early taps " + String(tally.early) + " · Deadline taps " + String(tally.deadline))
                if tally.deadlineWithoutAllowance > 0 { Text("Zero early allowance on " + String(tally.deadlineWithoutAllowance) + " of those deadline taps.") }
                if tally.otherAlerts > 0 { Text("Unclassified alerts · " + String(tally.otherAlerts)) }
            }
            if tally.closedWithoutAlert > 0 { Text("Closed without a recorded tap · " + String(tally.closedWithoutAlert)) }
            if tally.overdueWithoutAlert > 0 { Text("Deadline passed without a recorded tap · " + String(tally.overdueWithoutAlert)) }
        }.font(.footnote)
    }
}

private struct WakeDecisionSummary: View {
    let night: Night

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(night.diagnostic ?? night.arm.rawValue).font(.caption).foregroundStyle(.secondary)
            if let fired = night.fired, let position = night.positionInWindow {
                Text((night.arm == .benchmark ? "Reported " : "Tap requested ") + fired.formatted(date: .omitted, time: .standard))
                    .font(.footnote.bold())
                GeometryReader { area in
                    let width = max(0, area.size.width - 8)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.35)).frame(height: 3)
                        Capsule().fill(Color.mint).frame(width: 4 + width * min(1, max(0, position)), height: 3)
                        Circle().fill(.white).frame(width: 8, height: 8).offset(x: width * min(1, max(0, position)))
                    }.frame(maxHeight: .infinity)
                }.frame(height: 10).accessibilityHidden(true)
                HStack {
                    Text(night.earliest.formatted(date: .omitted, time: .shortened))
                    Spacer()
                    Text(night.latest.formatted(date: .omitted, time: .shortened))
                }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                let seconds = fired.timeIntervalSince(night.latest)
                let percent = Int((min(1, max(0, position)) * 100).rounded(.down))
                if position >= 0 && seconds < 1 {
                    Text(String(percent) + "% through the window").font(.footnote.bold())
                }
                Text(Self.offset(seconds)).font(.caption)
            }
            Text(night.wakeExplanation).font(.footnote)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func offset(_ seconds: Double) -> String {
        if abs(seconds) < 1 { return "Within 1 s of the deadline" }
        let total = Int(abs(seconds).rounded())
        let minutes = total / 60, remainder = total % 60
        let time = minutes == 0 ? String(remainder) + " s" :
            String(minutes) + " min" + (remainder == 0 ? "" : " " + String(remainder) + " s")
        return time + (seconds < 0 ? " before the deadline" : " after the deadline")
    }
}

struct WakeDecisionDetail: View {
    let night: Night
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                WakeDecisionSummary(night: night)
                if let armed = night.armedAt { time("Window armed", armed) }
                if night.arm != .benchmark {
                    Divider()
                    if let start = night.decisionLog?.scheduledStart { time("Monitoring scheduled", start) }
                    if let start = night.decisionLog?.startedAt { time("Monitoring started", start) }
                    else { Text("Monitoring start was not recorded.") }
                    if let start = night.earlyWakeStart { time("Early taps allowed from", start) }
                    if let log = night.decisionLog, night.arm == .adaptive {
                        if let check = log.firstEligibleCheck { time("First eligible check", check) }
                        Text("Eligible checks · " + String(log.eligibleChecks))
                        ForEach(WakeSignal.allCases.filter { log.signals.contains($0) }, id: \.self) { signal in
                            Text(signal.label)
                        }
                        if let date = log.coreBeforeEligibility { time("Fresh Core before eligibility", date) }
                        if let date = log.triggerStageEnd { time("Triggering Core ended", date) }
                    }
                    if let readings = night.wristStageReadings, !readings.isEmpty {
                        Divider()
                        Text("Wrist model").font(.headline)
                        Text(String(readings.count) + " estimates recorded for research. These estimates do not trigger the tap.")
                    }
                }
            }.font(.footnote).padding(.horizontal, 6).frame(maxWidth: .infinity, alignment: .leading)
        }.navigationTitle("Wake decision").toolbarTitleDisplayMode(.inline)
    }

    private func time(_ label: String, _ date: Date) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(date.formatted(date: .omitted, time: .standard)).monospacedDigit()
        }
    }
}

private struct SleepTrend: View {
    let days: [RecordedSleepDay]
    let scale: ResultsPeriod
    let interval: DateInterval

    var body: some View {
        let average = days.map(\.secondsAsleep).reduce(0, +) / Double(days.count)
        let monthly = scale == .year
        let groups = Dictionary(grouping: days) { day in monthly ? ResultsPeriod.month.interval(at: day.id).start : day.id }
        VStack(alignment: .leading, spacing: 4) {
            Text(sleepTime(average)).font(.title3.bold()).foregroundStyle(.mint)
            Text("Average main sleep").font(.footnote)
            Text(String(days.count) + (days.count == 1 ? " recorded day" : " recorded days")).font(.caption2).foregroundStyle(.secondary)
            Chart {
                ForEach(groups.keys.sorted(), id: \.self) { date in
                    if let readings = groups[date] {
                        ForEach(Array(StageChart.names.prefix(3)), id: \.self) { stage in
                            let seconds = readings.reduce(0.0) { $0 + ($1.stageSeconds[stage] ?? 0) }
                            BarMark(x: .value(monthly ? "Month" : "Day", date, unit: monthly ? .month : .day),
                                    y: .value("Hours asleep", seconds / Double(readings.count) / 3600))
                                .foregroundStyle(by: .value("Stage", stage))
                        }
                    }
                }
            }
            .chartForegroundStyleScale(domain: StageChart.names, range: StageChart.palette)
            .chartLegend(.hidden)
            .chartXScale(domain: interval.start...interval.end)
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisValueLabel(format: monthly ? .dateTime.month(.narrow) : .dateTime.day()) } }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
            .frame(height: 74)
            ForEach(StageChart.names.indices, id: \.self) { i in
                let stage = StageChart.names[i]
                let seconds = days.reduce(0.0) { $0 + ($1.stageSeconds[stage] ?? 0) } / Double(days.count)
                HStack(spacing: 4) {
                    Circle().fill(StageChart.palette[i]).frame(width: 6, height: 6)
                    Text(stage)
                    Spacer()
                    Text(sleepTime(seconds)).monospacedDigit()
                }.font(.caption2).accessibilityElement(children: .combine)
            }
            Text(monthly ? "Hours per recorded night, averaged by month." : "Hours in the longest sleep ending each day.")
                .font(.caption2).foregroundStyle(.secondary)
        }.accessibilityIdentifier("sleep-trend")
    }
}
