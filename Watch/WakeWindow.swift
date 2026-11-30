import SwiftUI
import WatchKit
import Charts

@main
struct WakeWindowApp: App {
    @WKApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene { WindowGroup { Home() } }
}

struct Home: View {
    @ObservedObject var alarm = Alarm.shared
    @State private var editing: WakeWindow?
    @State private var playedTap = false
    var body: some View {
        NavigationStack {
            List {
                Section("Wake windows") {
                    ForEach(alarm.windows) { window in
                        HStack(spacing: 4) {
                            Button {
                                editing = window
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(clock(window.start)).font(.headline)
                                    Text("to " + clock(window.end)).font(.caption).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Edit window from " + clock(window.start) + " to " + clock(window.end))
                            Toggle("Enable window", isOn: Binding(get: { alarm.isOn(window) },
                                                                  set: { alarm.setWindow(window, enabled: $0) }))
                                .labelsHidden().toggleStyle(.switch).tint(.green)
                                .accessibilityLabel("Alarm from " + clock(window.start) + " to " + clock(window.end))
                                .disabled(!alarm.isOn(window) && alarm.current?.closed == false)
                        }
                    }
                    Button { editing = WakeWindow(start: 425, end: 450, minimum: 480) }
                        label: { Label("Add window", systemImage: "plus") }
                }
                NavigationLink { Results() } label: { Label("Results", systemImage: "chart.xyaxis.line") }
                if let n = alarm.current, !n.closed {
                    Section(n.diagnostic ?? n.arm.rawValue) {
                        if n.diagnostic == "Battery baseline" {
                            Text("Use your usual alarm. Finish this reading when you wake.")
                            Button("Finish reading") { alarm.endBaseline() }
                        } else {
                        Text(n.earliest.formatted(date: .abbreviated, time: .shortened))
                        Text("By " + n.latest.formatted(date: .omitted, time: .shortened))
                        if n.arm == .adaptive {
                            Text(n.allowance > 0 ? "May wake up to " + String(n.allowance) + " min early after your protected sleep time and a fresh Core estimate." : "Learning favors the latest time tonight.")
                        }
                        if n.arm == .benchmark {
                            Text("Use AutoSleep Light Sleep with these bounds. Turn Arousal off. This app stays silent.")
                            NavigationLink("Record AutoSleep wake") { BenchmarkLog(night: n) }
                        } else if let reason = n.reason { Text(reason) }
                        Button(n.fired == nil ? "Skip this night" : "Stop alarm") { alarm.finish("Skipped") }
                        }
                    }
                }
                if !alarm.notice.isEmpty { Text(alarm.notice) }
                if let n = alarm.current, n.fired != nil, n.diagnostic == nil {
                    NavigationLink("Log how I feel") { Outcome(id: n.id) }
                }
                Section {
                    Button {
                        WKInterfaceDevice.current().play(.notification)
                        playedTap = true
                    } label: {
                        Label(playedTap ? "Tap again" : "Test wrist tap", systemImage: "hand.tap")
                    }
                    if playedTap { Text("Did you feel it? This preview uses no trial night.").font(.footnote) }
                }
                if alarm.current?.closed != false {
                    NavigationLink("Daytime test") {
                        List {
                            Text("Wear the watch, start the test and lower your wrist. Expect a tap in two minutes.")
                            Button("Start 2-minute test") { alarm.startMeasurement(baseline: false) }
                                .disabled(alarm.current?.closed == false)
                        }.navigationTitle("Daytime test")
                    }
                    NavigationLink("Battery baseline") {
                        List {
                            Text("For an ordinary sleep-tracking night, use your usual alarm. Start at bedtime and finish on waking, before charging.")
                            Button("Start reading") { alarm.startMeasurement(baseline: true) }
                                .disabled(alarm.current?.closed == false)
                        }.navigationTitle("Battery baseline")
                    }
                }
                Button("Sleep & heart access") { alarm.requestSleepAccess() }

            }.navigationTitle("Smart Wake")
             .sheet(item: $editing) { window in WindowEditor(draft: window) }
        }
    }
}

struct WindowEditor: View {
    @ObservedObject var alarm = Alarm.shared
    @Environment(\.dismiss) private var dismiss
    @State var draft: WakeWindow
    var body: some View {
        NavigationStack {
            List {
                Group {
                    NavigationLink("Earliest · " + clock(draft.start)) { ClockEditor(title: "Earliest", value: $draft.start) }
                    NavigationLink("Latest · " + clock(draft.end)) { ClockEditor(title: "Latest", value: $draft.end) }
                    Picker("Minimum sleep", selection: $draft.minimum) {
                        ForEach(Array(stride(from: 420, through: 600, by: 15)), id: \.self) { Text(sleepDuration($0)).tag($0) }
                    }
                }.disabled(alarm.isOn(draft))
                if alarm.isOn(draft) { Text("Switch this window off to edit it.").font(.footnote) }
                else {
                    let valid = Trial.bounds(from: draft.start, to: draft.end, now: Date()) != nil
                    if !valid { Text("Choose a window 1–28 minutes wide.") }
                    Button("Save window") { alarm.saveWindow(draft); dismiss() }.disabled(!valid)
                    if alarm.windows.contains(where: { $0.id == draft.id }) {
                        Button("Delete window", role: .destructive) { alarm.removeWindow(draft); dismiss() }
                    }
                }
            }.navigationTitle("Wake window")
        }
    }
}

private func sleepDuration(_ minutes: Int) -> String {
    let hours = String(minutes / 60) + " hr"
    return minutes % 60 == 0 ? hours : hours + " " + String(minutes % 60) + " min"
}

func clock(_ minutes: Int) -> String {
    let date = Calendar.current.date(from: DateComponents(hour: minutes/60, minute: minutes%60)) ?? Date()
    return date.formatted(date: .omitted, time: .shortened)
}

struct ClockEditor: View {
    let title: String
    @Binding var value: Int
    var body: some View {
        Form {
            Picker("Hour (24h)", selection: Binding(get: { value/60 }, set: { value = $0*60 + value%60 })) {
                ForEach(0..<24, id: \.self) { Text(String($0)).tag($0) }
            }
            Picker("Minute", selection: Binding(get: { value%60 }, set: { value = (value/60)*60 + $0 })) {
                ForEach(0..<60, id: \.self) { Text(String(format: "%02d",$0)).tag($0) }
            }
            Text(clock(value))
        }.navigationTitle(title)
    }
}

struct BenchmarkLog: View {
    let night: Night
    @State var offset = 0
    @Environment(\.dismiss) var dismiss
    var body: some View {
        let wake = night.latest.addingTimeInterval(Double(-offset)*60)
        Form {
            Text("Enter the alarm time shown by AutoSleep.")
            Stepper("Minutes early: " + String(offset), value: $offset, in: 0...Int(night.latest.timeIntervalSince(night.earliest)/60))
            Text(wake.formatted(date: .omitted, time: .shortened))
            Button("Save actual alarm") {
                Alarm.shared.update(night.id) { $0.fired = wake; $0.closed = true; $0.reason = "AutoSleep · self-reported"; $0.batteryEnd = Alarm.shared.battery(); $0.batteryEndAt = Date() }
                dismiss()
            }.disabled(wake > Date())
        }.navigationTitle("Benchmark")
    }
}

struct Outcome: View {
    let id: UUID
    @ObservedObject var alarm = Alarm.shared
    @State var assignedWake = false
    @State var morning = 5
    @State var afternoon = 5
    var body: some View {
        Form {
            if let night = alarm.nights.first(where: { $0.id == id }), let woke = night.fired {
                if let score = night.grogginess { Text("Morning grogginess: " + String(score) + "/10") }
                else {
                    Stepper("Grogginess " + String(morning) + "/10", value: $morning, in: 1...10)
                    Text("1 = clear. 10 = very groggy. Rate within 30 min of the alarm.")
                    Toggle("Assigned alarm woke me", isOn: $assignedWake)
                    Text("Leave off for a backup alarm, natural wake, or if unsure. These entries stay out of the comparison.")
                    Button("Save morning") {
                        alarm.update(id) { $0.grogginess = morning; $0.ratedAt = Date(); $0.wokeToAssignedAlarm = assignedWake }
                    }
                }
                if let ms = night.reactionMS { Text("Reaction: " + String(ms) + " ms") }
                else { NavigationLink("Test reaction") { Reaction(id: id) } }
                if let score = night.afternoon { Text("Daytime sleepiness: " + String(score) + "/10") }
                else {
                    Stepper("Sleepiness " + String(afternoon) + "/10", value: $afternoon, in: 1...10)
                    Text("1 = alert. 10 = very sleepy. Record 4–12 hours after waking.")
                    Button("Save daytime") { alarm.update(id) { $0.afternoon = afternoon } }
                        .disabled(!(14400...43200).contains(Date().timeIntervalSince(woke)))
                }
            }
        }.navigationTitle("Check-in")
    }
}

struct Reaction: View {
    let id: UUID
    @State var running = false
    @State var ready: ContinuousClock.Instant?
    @State var samples: [Int] = []
    @State var prompt = "Tap when Go appears. Use the same interval after waking each day."
    @State var round = 0
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack {
            Text(prompt)
            Button(ready != nil ? "Go" : running ? "Wait…" : "Start") {
                if let ready {
                    let seconds = ready.duration(to: .now).components
                    samples.append(Int(seconds.seconds)*1000 + Int(seconds.attoseconds/1_000_000_000_000_000))
                    if samples.count == 5 {
                        Alarm.shared.update(id) { $0.reactionMS = samples.sorted()[2]; $0.reactionAt = Date() }
                        dismiss()
                        return
                    }
                } else if running { prompt = "Too soon. Wait for Go." }
                running = true
                self.ready = nil
                round += 1
            }.tint(ready == nil ? .gray : .green)
        }.task(id: round) {
            guard running else { return }
            do { try await Task.sleep(for: .milliseconds(Int.random(in: 1200...3400))) } catch { return }
            ready = .now
            prompt = "Tap now · " + String(samples.count + 1) + "/5"
        }.navigationTitle("Reaction")
    }
}

struct Results: View {
    @ObservedObject var alarm = Alarm.shared
    var body: some View {
        List {
            if let latest = alarm.nights.last(where: { $0.fired != nil }) {
                Section("Latest sleep") { SleepTimeline(night: latest) }
            } else {
                Section("Sleep stages") {
                    Text("Your first completed night will appear here with its alarm time.").font(.footnote)
                }
            }
            Section("Learning") {
                ForEach([Arm.fixed, .benchmark], id: \.self) { other in
                    let scores = Trial.comparisons(alarm.nights, against: other)
                    VStack(alignment: .leading) {
                        Text("Adaptive vs " + other.rawValue)
                        Text(String(scores.count) + " rated pairs").font(.caption)
                        if !scores.isEmpty {
                            let improvement = scores.reduce(0,+) / Double(scores.count)
                            Text(String(format: "%.1f points ", abs(improvement)) + (improvement >= 0 ? "less groggy" : "more groggy") + " on Adaptive").font(.footnote)
                        }
                    }
                }
                Text("Includes nights Adaptive waited for the deadline. Your window can expand after repeated better mornings with no worse daytime ratings.").font(.footnote)
            }
            ForEach(Arm.allCases, id: \.self) { arm in
                let rows = alarm.nights.filter { $0.arm == arm && $0.usable }
                Section(arm.rawValue) {
                    Text(String(rows.count) + " usable / " + String(alarm.nights.filter { $0.arm == arm }.count) + " assigned")
                    if !rows.isEmpty {
                        Text(String(format: "%.1f/10 groggy · %.1f min early", Double(rows.compactMap(\.grogginess).reduce(0,+))/Double(rows.count), rows.compactMap(\.earlyMinutes).reduce(0,+)/Double(rows.count)))
                    }
                    let daytime = rows.compactMap(\.afternoon)
                    if !daytime.isEmpty {
                        Text(String(format: "%.1f/10 daytime · %d ratings", Double(daytime.reduce(0,+))/Double(daytime.count), daytime.count))
                    }
                    let reactions = rows.compactMap(\.reactionMS).sorted()
                    if !reactions.isEmpty { Text("Median reaction: " + String(reactions[reactions.count/2]) + " ms · " + String(reactions.count) + " tests") }
                }
            }
            ForEach((alarm.nights + alarm.diagnostics).sorted { ($0.armedAt ?? $0.earliest) > ($1.armedAt ?? $1.earliest) }) { n in
                Section(n.latest.formatted(date: .abbreviated, time: .omitted)) {
                    Text(n.diagnostic ?? n.arm.rawValue)
                    if let reason = n.reason { Text(reason) }
                    if let a = n.batteryStart, let b = n.batteryEnd, let start = n.armedAt, let end = n.batteryEndAt {
                        Text(String(format: "Battery %d%% → %d%% over %.1f hr", a, b, end.timeIntervalSince(start)/3600))
                    }
                    if let reads = n.stageReads {
                        Text("Stage updates: " + String(reads))
                        if let age = n.freshestStageSeconds {
                            Text(String(format: "Freshest stage: %.0f sec old", age))
                        } else { Text("No watch stages received") }
                    }
                    if let error = n.stageError { Text(error) }
                    if let pulse = n.pulseAtAlarm {
                        if let age = pulse.ageSeconds {
                            Text(String(format: "Heart rate at tap · last reading %.0f min ago", age/60))
                            if let delta = pulse.deltaBPM {
                                Text(String(format: "%+.0f bpm from earlier readings", delta))
                            } else { Text("Too few recent or baseline readings for a comparison.") }
                        } else { Text("No recent heart-rate readings available at the tap.") }
                    }
                    if n.reason == Trigger.deadline.rawValue, let fired = n.fired {
                        Text(String(format: "Tap requested %+.1f sec from deadline", fired.timeIntervalSince(n.latest)))
                    }
                    if let onset = n.estimatedOnset, let minutes = n.observedSleepMinutes {
                        Text("Estimated onset " + onset.formatted(date: .omitted, time: .shortened) + " · " + String(minutes) + " min observed asleep")
                    }
                    if let fired = n.fired {
                        Text(fired.formatted(date: .omitted, time: .shortened))
                        if n.diagnostic == nil {
                            NavigationLink("Sleep stages") { ScrollView { SleepTimeline(night: n).padding(.horizontal, 6) } }
                            NavigationLink("Check-in") { Outcome(id: n.id) }
                        }
                    }
                }
            }
        }.navigationTitle("Results")
    }
}

struct SleepTimeline: View {
    let night: Night
    @State private var bands: [SleepBand] = []
    @State private var message = "Loading sleep stages…"
    private let labels = ["Deep", "Core", "REM", "Awake"]
    private let colors: [Color] = [.indigo, .blue, .cyan, .orange]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let wake = night.fired {
                Label("Alarm " + wake.formatted(date: .omitted, time: .shortened), systemImage: "bell.fill")
                    .font(.headline)
                if let first = bands.first, let last = bands.last {
                    Chart {
                        ForEach(bands) { band in
                            if let index = labels.firstIndex(of: band.stage) {
                                RectangleMark(xStart: .value("Start", band.start), xEnd: .value("End", band.end),
                                              yStart: .value("Low", Double(index) - 0.32), yEnd: .value("High", Double(index) + 0.32))
                                    .foregroundStyle(colors[index])
                                    .accessibilityLabel(band.stage)
                            }
                        }
                        RuleMark(x: .value("Alarm", wake)).foregroundStyle(.primary)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                    }
                    .chartYScale(domain: -0.6...3.6)
                    .chartXScale(domain: min(first.start, wake)...max(last.end, wake))
                    .chartYAxis {
                        AxisMarks(position: .leading, values: [0, 1, 2, 3]) { mark in
                            AxisGridLine()
                            if let i = mark.as(Int.self) { AxisValueLabel { Text(labels[i]).font(.caption2) } }
                        }
                    }
                    .chartXAxis(.hidden)
                    .frame(height: 90)
                    HStack {
                        Text(min(first.start, wake), style: .time)
                        Spacer()
                        Text(max(last.end, wake), style: .time)
                    }.font(.caption2)
                    let atWake = bands.first { $0.start <= wake && wake < $0.end }
                    Text(atWake.map { "At alarm · " + $0.stage } ?? "Stage at alarm unknown").font(.caption)
                    Text("Apple Watch estimates · dashed line marks alarm").font(.caption2).foregroundStyle(.secondary)
                } else { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .task(id: night.id) {
            do {
                let loaded = try await Alarm.shared.timeline(for: night)
                guard !Task.isCancelled else { return }
                bands = loaded
                message = "No stage records available. Allow sleep access and reopen Results after the watch syncs."
            } catch {
                if !Task.isCancelled { bands = []; message = "Sleep records unavailable. Reopen Results to retry." }
            }
        }
    }
}
