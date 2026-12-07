import SwiftUI
import WatchKit
import Charts
import ImageIO

@main
struct WakeWindowApp: App {
    @WKApplicationDelegateAdaptor(Delegate.self) var delegate
    var body: some Scene { WindowGroup { Home() } }
}

struct Home: View {
    private enum Attempt: Equatable { case add, enable(UUID) }
    @State private var rejected: Attempt?
    @State private var travel: CGFloat = 0
    @State private var accessAttempt: Attempt?
    @State private var accessAlert = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var alarm = Alarm.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var editing: WakeWindow?
    var body: some View {
        NavigationStack {
          ScrollViewReader { scroll in
            List {
                Section {
                    ForEach(alarm.windows) { window in
                        HStack(spacing: 4) {
                            Button {
                                editing = window
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(clock(window.start)).font(.headline)
                                    Text("to " + clock(window.end)).font(.caption).foregroundStyle(.secondary)
                                    if alarm.isOn(window), let arm = alarm.current?.arm {
                                        Text(alarm.current?.diagnostic == Night.firstNightName ? "At latest time" : (arm == .benchmark ? "Set in AutoSleep" : arm.rawValue)).font(.caption2)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Edit window from " + clock(window.start) + " to " + clock(window.end))
                            if !alarm.isOn(window) && (!alarm.healthConnection.canArm || rejected == .enable(window.id)) {
                                Button { reject(.enable(window.id)) } label: {
                                    AccessSwitch(travel: rejected == .enable(window.id) ? travel : 0)
                                }.buttonStyle(.plain)
                                .accessibilityLabel("Enable window")
                                .accessibilityValue("Off")
                                .simultaneousGesture(DragGesture(minimumDistance: 8).onEnded { value in
                                    if abs(value.translation.width) > abs(value.translation.height) { reject(.enable(window.id)) }
                                })
                            } else {
                              Toggle("Enable window", isOn: Binding(get: { alarm.isOn(window) }, set: { enabled in
                                  Task {
                                      await alarm.setWindow(window, enabled: enabled)
                                      if enabled && !alarm.healthConnection.canArm { reject(.enable(window.id)) }
                                  }
                              }))
                                .labelsHidden().toggleStyle(.switch).tint(.green)
                                .accessibilityLabel("Alarm from " + clock(window.start) + " to " + clock(window.end))
                                .disabled(!alarm.healthConnection.allowsSwitch(isOn: alarm.isOn(window), anotherAlarmActive: alarm.current?.closed == false && !alarm.daytimeTestHasRung))
                            }
                        }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 2) {
                        SunriseTitle()
                        wakeWindowsHeader
                    }
                }
                HomeResultsLink()
                if let n = alarm.current, !n.closed {
                    Section(n.diagnostic ?? n.arm.rawValue) {
                        Text(n.earliest.formatted(date: .abbreviated, time: .shortened))
                        Text("By " + n.latest.formatted(date: .omitted, time: .shortened))
                        if n.arm == .adaptive && alarm.healthDataPaused {
                            Text("Health data paused. Alarm at the latest time.")
                        } else if n.arm == .adaptive {
                            Text(n.allowance > 0 ? "May wake up to " + String(n.allowance) + " min early if your watch detects Core sleep." : "Learning favors the latest time tonight.")
                        }
                        if n.arm == .benchmark {
                            Text("Use AutoSleep Light Sleep with these bounds. Turn Arousal off. This app stays silent.")
                            NavigationLink("Record AutoSleep wake") { BenchmarkLog(night: n) }
                        } else if let reason = n.reason { Text(reason) }
                        Button(n.fired == nil ? "Skip this night" : "Stop alarm") { alarm.finish("Skipped") }
                    }
                }
                if !alarm.notice.isEmpty { Text(alarm.notice) }
                if let n = alarm.current, n.fired != nil, n.diagnostic == nil {
                    NavigationLink("Log how I feel") { Outcome(id: n.id) }
                }
                Section {
                    Toggle("Alarm sound", isOn: $alarm.alarmSound).tint(.green)
                        .accessibilityIdentifier("alarm-sound")
                    if alarm.alarmSound && !alarm.audibleNotificationsReady {
                        Button("Allow alarm sound") { Task { await alarm.checkSoundPermission(prompt: true) } }
                    }
                }
                HealthAccessRow()
                if alarm.current?.closed != false {
                    NavigationLink("Daytime test") {
                        List {
                            Text("Wear your watch, start a test and lower your wrist.")
                            Button("Start 1-minute test") { alarm.startDaytimeTest(minutes: 1) }
                                .disabled(alarm.current?.closed == false)
                            Button("Start 2-minute test") { alarm.startDaytimeTest() }
                                .disabled(alarm.current?.closed == false)
                        }.navigationTitle("Daytime test")
                    }.accessibilityIdentifier("daytime-test")
                }
            }.navigationTitle("")
             .toolbarTitleDisplayMode(.inline)
             .sheet(item: $editing) { window in WindowEditor(draft: window, accessLost: { reject(.add) }) }
             .task(id: rejected) {
                 guard rejected != nil else { return }
                 do {
                     try await Task.sleep(for: .milliseconds(30))
                     withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { travel = 0.85 }
                     try await Task.sleep(for: .milliseconds(230))
                     withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { travel = 0 }
                     try await Task.sleep(for: .milliseconds(170))
                     accessAttempt = rejected
                     accessAlert = true
                     rejected = nil
                 } catch { travel = 0 }
             }
             .alert(alarm.healthConnection == .needsConnection ? "Connect Health first" : "Check Health access", isPresented: $accessAlert, presenting: accessAttempt) { attempt in
                 Button(alarm.healthDataPaused ? "Resume data use" : "OK") {
                     Task { @MainActor in
                         try? await Task.sleep(for: .milliseconds(250))
                         withAnimation(reduceMotion ? nil : .easeInOut) { scroll.scrollTo("health-access", anchor: .center) }
                         await alarm.setHealthDataEnabled(true)
                         if attempt == .add && alarm.healthConnection.canArm { openNewWindow() }
                     }
                 }
                 if alarm.healthDataPaused { Button("Cancel", role: .cancel) {} }
             } message: { _ in
                 if alarm.healthDataPaused {
                     Text("Use your existing Health permissions again?")
                 } else if case .readings = alarm.healthConnection {
                     Text("Smart Wake is waiting for readable Sleep and Heart Rate data.")
                 } else {
                     Text("Connect Sleep and Heart Rate before adding or turning on a wake window.")
                 }
             }
             .onChange(of: scenePhase, initial: true) { _, phase in
                 if phase == .active {
                     #if DEBUG
                     alarm.startRequestedDaytimeTest()
                     #endif
                     Task { await alarm.checkHealth(afterPermissionChange: true) }
                     Task { await alarm.checkSoundPermission(prompt: false) }
                 }
             }
          }
        }
    }
    private var wakeWindowsHeader: some View {
        HStack {
            Text("Wake windows")
            Spacer()
            Button {
                guard alarm.healthConnection.canArm else { reject(.add); return }
                openNewWindow()
            } label: {
                if rejected == .add { AccessSwitch(travel: travel) }
                else { Image(systemName: "plus.circle.fill").font(.title3).frame(minWidth: 42, minHeight: 40) }
            }.buttonStyle(.plain).foregroundStyle(.green).accessibilityLabel("Add window")
        }
    }

    private func openNewWindow() {
        editing = WakeWindow(start: 425, end: 450)
    }

    private func reject(_ attempt: Attempt) {
        guard rejected == nil, !accessAlert else { return }
        travel = 0
        rejected = attempt
    }
}

private struct AccessSwitch: View {
    let travel: CGFloat
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color.gray.opacity(0.4))
            Capsule().fill(.green).opacity(Double(travel))
            Circle().fill(.white).padding(2).offset(x: 18 * travel)
                .frame(width: 26, height: 26)
        }.frame(width: 44, height: 26)
         .frame(minHeight: 40).contentShape(Rectangle())
    }
}

private struct SunriseTitle: View {
    private static let artwork: CGImage? = {
        guard let url = Bundle.main.url(forResource: "sunrise-banner", withExtension: "jpg"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }()

    var body: some View {
        Text("Smart Wake")
            .font(.system(.title3, design: .rounded).weight(.bold))
            .foregroundStyle(.white)
            .textCase(nil)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, minHeight: 47, alignment: .leading)
            .background {
                GeometryReader { size in
                    if let artwork = Self.artwork {
                        Image(decorative: artwork, scale: 2, orientation: .up)
                            .resizable().scaledToFill()
                            .frame(width: size.size.width, height: size.size.height)
                            .clipped()
                            .overlay {
                                LinearGradient(stops: [
                                    .init(color: .black.opacity(0.60), location: 0),
                                    .init(color: .black.opacity(0.42), location: 0.48),
                                    .init(color: .clear, location: 0.72),
                                    .init(color: .black.opacity(0.48), location: 1)
                                ], startPoint: .leading, endPoint: .trailing)
                            }
                    }
                }.accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("smart-wake-banner")
    }
}

private struct HealthAccessRow: View {
    @ObservedObject var alarm = Alarm.shared

    var body: some View {
        Section("Health") {
            HStack {
                Button {
                    Task { await alarm.setHealthDataEnabled(!alarm.healthSwitchOn) }
                } label: {
                    Text("Use sleep & heart data").frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain).accessibilityHidden(true)
                Toggle("Use sleep & heart data", isOn: Binding(
                    get: { alarm.healthSwitchOn },
                    set: { enabled in Task { await alarm.setHealthDataEnabled(enabled) } }
                ))
                .labelsHidden().toggleStyle(.switch).tint(.green)
                .accessibilityIdentifier("health-access-switch")
            }
            .disabled(alarm.requestingHealthAccess)
            .id("health-access")

            if alarm.showHealthRecovery && !alarm.healthSwitchOn {
                Text("To review Apple permissions on this watch, open Settings → Health → Apps → Smart Wake.")
                    .font(.footnote).accessibilityIdentifier("health-permission-recovery")
            }
            if alarm.healthDataPaused {
                Text("Paused in Smart Wake.").font(.footnote)
            } else if alarm.checkingHealth && !alarm.healthConnection.canArm {
                Text("Checking Health…").font(.footnote)
            } else if alarm.healthConnection == .firstNight {
                Text("First night · uses latest time").font(.footnote)
            } else if case let .readings(sleep, heart) = alarm.healthConnection, !sleep || !heart {
                if !sleep { Text("Waiting for a sleep record.").font(.footnote) }
                if !heart { Text("Waiting for a heart-rate reading.").font(.footnote) }
                if !sleep && heart {
                    Button(alarm.sleepConfirmedByUser ? "Use latest time tonight" : "Sleep is on") {
                        alarm.confirmFirstNightSleepAccess()
                    }.accessibilityIdentifier("confirm-first-night")
                }
            } else if case let .unavailable(message) = alarm.healthConnection {
                Text(message).font(.footnote)
            }
            if alarm.sleepConfirmedByUser && alarm.healthSwitchOn {
                Text("Sleep access confirmed by you").font(.footnote)
                Button("I turned Sleep off") { alarm.clearSleepConfirmation() }
                    .accessibilityIdentifier("clear-sleep-confirmation")
            }
        }

    }

}

struct WindowEditor: View {
    @ObservedObject var alarm = Alarm.shared
    @Environment(\.dismiss) private var dismiss
    @State var draft: WakeWindow
    let accessLost: () -> Void
    @State private var options = false

    private var canSave: Bool {
        !alarm.isOn(draft) && Trial.bounds(from: draft.start, to: draft.end, now: Date()) != nil
    }

    private func save() {
        guard canSave else { return }
        Task {
            let isNew = !alarm.windows.contains(where: { $0.id == draft.id })
            if isNew { await alarm.checkHealth() }
            let saved = alarm.saveWindow(draft)
            dismiss()
            if !saved && isNew && !alarm.healthConnection.canArm { accessLost() }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 4) {
                WindowDial(window: $draft, editable: !alarm.isOn(draft), canSave: canSave, save: save)
                HStack(spacing: 6) {
                    if alarm.isOn(draft) {
                        Button("Turn off to edit") {
                            Task { await alarm.setWindow(draft, enabled: false) }
                        }
                    } else {
                        Button("Save window", action: save).disabled(!canSave)
                    }
                    Button { options = true } label: { Image(systemName: "ellipsis") }
                        .frame(width: 38).accessibilityLabel("Window options")
                }.controlSize(.small)
            }
            .padding(.horizontal, 4)
            .navigationTitle("").toolbarTitleDisplayMode(.inline)
            .sheet(isPresented: $options) {
                NavigationStack {
                    List {
                        if draft.minutes > Trial.liveMinutes {
                            Text("Live sensing starts at " + clock((draft.end - Trial.liveMinutes + 1440) % 1440) + ".")
                        } else { Text("Live sensing covers this window on adaptive nights.") }
                        if alarm.windows.contains(where: { $0.id == draft.id }) && !alarm.isOn(draft) {
                            Button("Delete window", role: .destructive) { alarm.removeWindow(draft); dismiss() }
                        }
                    }.navigationTitle("Window options")
                }
            }
        }
    }
}

func clock(_ minutes: Int) -> String {
    let date = Calendar.current.date(from: DateComponents(hour: minutes/60, minute: minutes%60)) ?? Date()
    return date.formatted(date: .omitted, time: .shortened)
}

private struct WindowDial: View {
    @Binding var window: WakeWindow
    let editable: Bool
    let canSave: Bool
    let save: () -> Void
    @State private var earliest = true
    @State private var crown = 0.0
    @FocusState private var dialFocused: Bool
    @Environment(\.scenePhase) private var scenePhase

    // Hold the time scale steady during each edit. Pan at either end to allow
    // arbitrary clock times, including a range that crosses midnight.
    private static let span = 120
    @State private var lastClick: ContinuousClock.Instant?
    @State private var origin: Int
    @State private var dragWindow: WakeWindow?
    @State private var draggingStart = true

    init(window: Binding<WakeWindow>, editable: Bool, canSave: Bool, save: @escaping () -> Void) {
        _window = window
        self.editable = editable
        self.canSave = canSave
        self.save = save
        _origin = State(initialValue: window.wrappedValue.start - (Self.span - window.wrappedValue.minutes) / 2)
    }

    private func startOffset(_ value: WakeWindow) -> Int {
        (value.start - origin + 2160) % 1440 - 720
    }

    private func minuteClick() {
        let now = ContinuousClock.now
        // Keep slow minute-by-minute feedback distinct; rapid scrubbing must never queue old clicks.
        if let lastClick, lastClick.duration(to: now) < .milliseconds(65) { return }
        lastClick = now
        WKInterfaceDevice.current().play(.click)
    }

    private func update(_ value: WakeWindow, click: Bool) {
        guard editable, value != window else { return }
        let offset = startOffset(value)
        if offset < 0 { origin = value.start }
        if offset + value.minutes > Self.span { origin = value.start + value.minutes - Self.span }
        window = value
        if click { minuteClick() }
    }

    private func turn(_ delta: Int, click: Bool) {
        var next = window
        next.turn(by: delta, earliest: earliest)
        update(next, click: click)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                GeometryReader { geometry in
                    let size = geometry.size
                    let center = CGPoint(x: size.width/2, y: size.height-3)
                    let radius = min(center.x-10, center.y-10)
                    let start = Double(startOffset(window)) / Double(Self.span)
                    let end = start + Double(window.minutes) / Double(Self.span)
                    Canvas { context, _ in
                        func arch(_ lower: Double, _ upper: Double) -> Path {
                            var path = Path()
                            path.addArc(center: center, radius: radius,
                                        startAngle: .degrees(180 + 180*lower),
                                        endAngle: .degrees(180 + 180*upper), clockwise: false)
                            return path
                        }
                        context.stroke(arch(0, 1), with: .color(.gray.opacity(0.6)),
                                       style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        context.stroke(arch(start, end), with: .color(.green),
                                       style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        for minute in 0...Self.span {
                            let angle = Double.pi * (1 + Double(minute) / Double(Self.span))
                            let major = (origin + minute).isMultiple(of: 5)
                            let outer = radius - 4
                            let inner = outer - (major ? 5 : 2)
                            var tick = Path()
                            tick.move(to: CGPoint(x: center.x + outer * cos(angle), y: center.y + outer * sin(angle)))
                            tick.addLine(to: CGPoint(x: center.x + inner * cos(angle), y: center.y + inner * sin(angle)))
                            context.stroke(tick, with: .color(.white.opacity(major ? 0.65 : 0.35)),
                                           lineWidth: major ? 1 : 0.6)
                        }
                        for active in [false, true] {
                            let fraction = (active == earliest) ? start : end
                            let angle = .pi * (1 + fraction)
                            let pos = CGPoint(x: center.x + radius*cos(angle), y: center.y + radius*sin(angle))
                            let r: CGFloat = active ? 7 : 6
                            let handle = Path(ellipseIn: CGRect(x: pos.x-r, y: pos.y-r, width: 2*r, height: 2*r))
                            context.fill(handle, with: .color(.black))
                            context.stroke(handle, with: .color(active ? .white : .green), lineWidth: 2.5)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                        guard editable else { return }
                        func position(_ p: CGPoint) -> Double {
                            atan2(max(0, center.y-p.y), center.x-p.x) / .pi
                        }
                        let touch = position(event.startLocation)
                        if dragWindow == nil {
                            dragWindow = window
                            draggingStart = abs(touch-start) <= abs(touch-end)
                            select(draggingStart)
                        }
                        guard var next = dragWindow else { return }
                        let delta = Int(((position(event.location)-touch) * Double(Self.span)).rounded())
                        next.turn(by: delta, earliest: draggingStart)
                        update(next, click: true)
                    }.onEnded { _ in dragWindow = nil })
                }
            }
            .frame(height: 85)
            .focusable(editable).focused($dialFocused)
            .digitalCrownRotation($crown, from: -1_000_000, through: 1_000_000, by: 1,
                                  sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: false)
            .onChange(of: crown) { old, new in
                turn(Int(new.rounded()) - Int(old.rounded()), click: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("wake-window-arch")
            .accessibilityLabel(earliest ? "Earliest wake time" : "Latest wake time")
            .accessibilityValue(clock(earliest ? window.start : window.end))
            .accessibilityAdjustableAction { direction in
                turn(direction == .increment ? 1 : -1, click: true)
            }
            .overlay(alignment: .bottom) {
                Button {
                    if earliest { select(false) }
                    else { save() }
                } label: {
                    VStack(spacing: 0) {
                        (Text(String(window.minutes)).font(.system(.title3, design: .rounded).weight(.semibold))
                            + Text(" min").font(.headline)).monospacedDigit()
                        if editable { Text(earliest ? "Next ›" : "Save ✓").font(.caption2).foregroundStyle(.green) }
                    }
                    .frame(minWidth: 72, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!editable || (!earliest && !canSave))
                .accessibilityLabel(earliest ? "Confirm earliest and select latest" : "Save both times")
                .accessibilityIdentifier("confirm-endpoint")
            }
            HStack(spacing: 4) {
                endpoint("Earliest", start: true)
                endpoint("Latest", start: false)
            }
        }
        .onAppear { dialFocused = editable }
        .onChange(of: editable) { _, enabled in dialFocused = enabled }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { dialFocused = editable }
        }
    }

    private func select(_ start: Bool) {
        guard editable else { return }
        earliest = start
        dialFocused = true
        WKInterfaceDevice.current().play(.click)
        // Restore the arch as the Crown recipient after the tapped control finishes its focus transition.
        Task { @MainActor in
            await Task.yield()
            dialFocused = editable
        }
    }

    private func endpoint(_ label: String, start: Bool) -> some View {
        let time = clock(start ? window.start : window.end)
        return Button { select(start) } label: {
            VStack(alignment: start ? .leading : .trailing, spacing: 0) {
                Text(time).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                Text(label).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: start ? .leading : .trailing)
            .padding(.horizontal, 5).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(earliest == start ? Color.green : .primary)
        .disabled(!editable).accessibilityLabel(label).accessibilityValue(time)
        .accessibilityHint("Select, then turn the Digital Crown")
        .accessibilityIdentifier(start ? "earliest-handle" : "latest-handle")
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

struct TrialResults: View {
    @ObservedObject var alarm = Alarm.shared
    var body: some View {
        List {
            Section("Learning") {
                AdaptiveTimingSummary(nights: alarm.nights)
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
            ForEach((alarm.nights + alarm.diagnostics.filter { !$0.isLegacyBatteryBaseline }).sorted { ($0.armedAt ?? $0.earliest) > ($1.armedAt ?? $1.earliest) }) { n in
                Section(n.latest.formatted(date: .abbreviated, time: .omitted)) {
                    Text(n.diagnostic ?? n.arm.rawValue)
                    NavigationLink("Wake decision") { WakeDecisionDetail(night: n) }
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
                    if let played = n.chimeStarted { Text(played ? "Chime playback started" : "Chime could not start") }
                    if let requested = n.soundNotificationRequested {
                        Text(requested ? "Sound notification requested" : "Sound notification unavailable")
                    }
                    if let expected = n.wristExpectedIntervals, expected > 0 {
                        Text("Wrist estimates · " + String(n.wristStageReadings?.count ?? 0) + " of " + String(expected))
                    }
                    if let issue = n.wristIssue { Text(issue) }
                    if let last = n.wristStageReadings?.last {
                        Text("Research estimate · " + last.stage.capitalized)
                        Text("At " + last.end.formatted(date: .omitted, time: .standard)
                             + (last.pulseAge == nil ? " · wrist motion" : " · pulse and wrist motion"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let pulse = n.pulseAtAlarm {
                        if let age = pulse.ageSeconds {
                            Text(String(format: "Heart rate at tap · last reading %.0f min ago", age/60))
                            if let delta = pulse.deltaBPM {
                                Text(String(format: "%+.0f bpm from earlier readings", delta))
                            } else { Text("Too few recent or baseline readings for a comparison.") }
                        } else { Text("No recent heart-rate readings available at the tap.") }
                    }
                    if let onset = n.estimatedOnset, let minutes = n.observedSleepMinutes {
                        Text("Estimated onset " + onset.formatted(date: .omitted, time: .shortened) + " · " + String(minutes) + " min observed asleep")
                    }
                    if n.fired != nil && n.diagnostic == nil {
                        NavigationLink("Sleep stages") { ScrollView { SleepTimeline(night: n).padding(.horizontal, 6) } }
                        NavigationLink("Check-in") { Outcome(id: n.id) }
                    }
                }
            }
        }.navigationTitle("Alarm history")
    }
}

private struct HomeResultsLink: View {
    @ObservedObject private var alarm = Alarm.shared

    private var displayedDay: RecordedSleepDay? {
        guard !alarm.healthDataPaused else { return nil }
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = ExampleSleepChart.recordedFixture { return RecordedSleepDay.latest(in: fixture) }
        #endif
        return alarm.recentSleepDay
    }

    var body: some View {
        let day = displayedDay
        let summary = day.map { $0.id.formatted(.dateTime.month(.abbreviated).day()) + " · " + sleepTime($0.secondsAsleep) + " asleep" }
            ?? (alarm.healthDataPaused ? "Sleep data paused" : "Sample night")
        NavigationLink { Results(wakeDate: day?.id ?? Date()) } label: {
            VStack(alignment: .leading, spacing: 4) {
                let title = Text("Results").font(.headline)
                if let day {
                    let date = Text(day.id, format: .dateTime.month(.abbreviated).day())
                        .font(.caption2).foregroundStyle(.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            title.fixedSize()
                            Spacer(minLength: 0)
                            date.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 2) { title; date }
                    }
                } else { title }
                Text(day.map { sleepTime($0.secondsAsleep) + " asleep" } ?? summary)
                    .font(.caption2).foregroundStyle(.secondary)
                if let day, let start = day.bands.first?.start, let end = day.bands.last?.end {
                    let wake = (alarm.nights + alarm.diagnostics.filter { $0.diagnostic == Night.firstNightName })
                        .compactMap(\.fired).filter { $0 >= start && $0 <= end.addingTimeInterval(300) }.max()
                    StageChart(bands: day.bands, wake: wake, compact: true)
                } else if !alarm.healthDataPaused {
                    StageChart(bands: ExampleSleepChart.stages, wake: nil, compact: true, isExample: true)
                }
            }
            .lineLimit(nil)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 136, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 9, bottom: 0, trailing: 9))
        .accessibilityIdentifier("open-results")
        .accessibilityLabel("Results")
        .accessibilityValue(summary)
    }
}

struct ExampleSleepChart: View {
    let compact: Bool
    // Relative intervals for the labeled empty-state example only.
    static let stages: [SleepBand] = {
        let stages = ["Core", "Deep", "Core", "REM", "Core", "Deep", "Core", "Awake", "REM", "Core"]
        let minutes = [0, 18, 44, 62, 81, 117, 157, 181, 187, 209, 227]
        return stages.enumerated().map { i, stage in
            SleepBand(start: Date(timeIntervalSinceReferenceDate: Double(minutes[i] * 60)),
                      end: Date(timeIntervalSinceReferenceDate: Double(minutes[i+1] * 60)), stage: stage)
        }
    }()

    #if DEBUG && targetEnvironment(simulator)
    static let recordedFixture: [SleepBand]? = {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("SmartWakeResultsFixture") else { return nil }
        let offsets = args.contains("SmartWakePreviousNightFixture") ? [-380, -40, -8, -1] : [-380, -40, -8, -1, 0]
        let today = Date()
        return offsets.flatMap { offset -> [SleepBand] in
            let end = Calendar.current.date(byAdding: .day, value: offset, to: today)!
            let delta = end.timeIntervalSince(stages.last!.end)
            return stages.map {
                // A brief peak followed by a gap in the narrow-screen regression fixture.
                let finish = args.contains("SmartWakePeakFixture") && $0.stage == "Awake"
                    ? $0.start.addingTimeInterval(20) : $0.end
                return SleepBand(start: $0.start.addingTimeInterval(delta),
                                 end: finish.addingTimeInterval(delta), stage: $0.stage)
            }
        }
    }()
    #endif

    var body: some View {
        if compact {
            HStack(spacing: 6) {
                Text("Sample").font(.caption2).foregroundStyle(.secondary)
                StageChart(bands: Self.stages, wake: nil, compact: true, isExample: true)
            }.accessibilityLabel("Sample sleep stage preview")
        } else {
            VStack(alignment: .leading, spacing: 3) {
                Text("Sample night").font(.caption2).foregroundStyle(.secondary)
                StageChart(bands: Self.stages, wake: nil, compact: false, isExample: true)
                Text("Your watch data will replace this example.").font(.footnote)
            }
        }
    }
}

struct SleepTimeline: View {
    @ObservedObject private var alarm = Alarm.shared
    let night: Night
    var compact = false
    @State private var bands: [SleepBand] = []
    @State private var message = "Loading sleep stages…"

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let wake = night.fired, !compact {
                Label("Alarm " + wake.formatted(date: .omitted, time: .shortened), systemImage: "bell.fill")
                    .font(.headline)
            }
            if alarm.healthDataPaused {
                Text("Sleep data paused").font(.footnote)
            } else if bands.isEmpty {
                ExampleSleepChart(compact: compact)
                if !compact { Text(message).font(.footnote).foregroundStyle(.secondary) }
            } else {
                StageChart(bands: bands, wake: night.fired, compact: compact, isAlarmExcerpt: true)
            }
        }
        .task(id: alarm.healthDataPaused ? nil : night.id) {
            bands = []
            guard !alarm.healthDataPaused else { return }
            do {
                let loaded = try await alarm.timeline(for: night)
                guard !Task.isCancelled else { return }
                bands = loaded
                message = compact ? "No sleep stages yet" : "No stage records available. Check Sleep access and reopen Results after your watch syncs."
            } catch {
                if !Task.isCancelled { bands = []; message = "Sleep stages unavailable." }
            }
        }
    }
}

func sleepTime(_ seconds: Double) -> String {
    let minutes = max(0, Int((seconds / 60).rounded()))
    return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
}

private struct SleepScoreDetails: View {
    let episode: [SleepBand]
    @AppStorage("smartwake.scoreGoalMinutes") private var goal = SleepScore.defaultGoalMinutes
    var body: some View {
        let score = SleepScore(episode: episode, goalMinutes: goal)
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                if let score {
                    Text("\(score.total) / 100").font(.title2.bold()).foregroundStyle(.mint)
                }
                Text("Your sleep goal").font(.caption2).foregroundStyle(.secondary)
                HStack {
                    Button { goal -= 15 } label: { Image(systemName: "minus.circle") }
                        .disabled(goal <= 60).accessibilityLabel("Shorter sleep goal")
                    Spacer()
                    Text(sleepTime(Double(goal * 60))).font(.headline).monospacedDigit()
                    Spacer()
                    Button { goal += 15 } label: { Image(systemName: "plus.circle") }
                        .disabled(goal >= 720).accessibilityLabel("Longer sleep goal")
                }.buttonStyle(.borderless)
                Divider()
                Text("Time asleep · 70 points").font(.headline)
                if let score { Text("\(score.durationPoints) / 70 · " + sleepTime(score.asleepSeconds)).foregroundStyle(.mint) }
                Text("The share of your sleep goal you reached. Reaching the goal earns all 70 points.")
                Divider()
                Text("Continuity · 30 points").font(.headline)
                if let score { Text("\(score.continuityPoints) / 30 · " + sleepTime(score.awakeSeconds) + " awake during sleep").foregroundStyle(.mint) }
                Text("The share of recorded time spent asleep between first falling asleep and last waking. Awake time lowers these points.")
                Divider()
                Text("Smart Wake’s own summary. It needs at least 3 hours between first and last sleep, with known stages for 90% of that time. Stage proportions and alarm settings do not affect the score.")
                    .foregroundStyle(.secondary)
            }.font(.footnote).padding(.horizontal, 6)
        }.navigationTitle("Sleep score")
    }
}

struct StageChart: View {
    let bands: [SleepBand]
    let wake: Date?
    let compact: Bool
    var isExample = false
    var isAlarmExcerpt = false
    @ScaledMetric(relativeTo: .caption2) private var previewHeight: CGFloat = 64
    @State private var selected: String?
    @AppStorage("smartwake.scoreGoalMinutes") private var goal = SleepScore.defaultGoalMinutes
    static let names = ["Deep", "Core", "REM", "Awake"]
    static let palette: [Color] = [.indigo, .blue, .cyan, .orange]
    private var labels: [String] { Self.names }
    private var colors: [Color] { Self.palette }
    private let explanations = [
        "Deep is slow-wave sleep. It is usually harder to wake during this stage.",
        "Core is Apple’s name for lighter sleep. It normally fills much of the night.",
        "REM is rapid eye movement sleep. Vivid dreaming is common.",
        "Awake marks periods your watch estimated you were awake."
    ]

    var body: some View {
        if let first = bands.first, let last = bands.last {
            let lower = min(first.start, wake ?? first.start)
            let upper = max(last.end, wake ?? last.end)
            let totals = compact ? [:] : Dictionary(grouping: bands, by: \.stage).mapValues { intervals in
                intervals.reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) }
            }
            let asleep = labels.dropLast().reduce(0.0) { $0 + (totals[$1] ?? 0) }
            VStack(alignment: .leading, spacing: compact ? 0 : 6) {
                if compact {
                    StageTracePlot(bands: bands, wake: wake, domain: lower...upper, compact: true, selected: nil)
                        .frame(height: previewHeight).accessibilityHidden(true)
                } else {
                    DetailedStageTimeline(bands: bands, wake: wake, domain: lower...upper,
                                          selected: selected, isExample: isExample)
                        .id(DateInterval(start: lower, end: upper))
                }
                if !compact && !isAlarmExcerpt {
                    let score = isExample ? nil : SleepScore(episode: bands, goalMinutes: goal)
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(sleepTime(asleep))
                                .font(.headline).monospacedDigit()
                            Text("asleep").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 2)
                        NavigationLink {
                            SleepScoreDetails(episode: isExample ? [] : bands)
                        } label: {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("Score ›").font(.caption2)
                                Text(score.map { "\($0.total)/100" } ?? "Details")
                                    .font(.headline.monospacedDigit()).foregroundStyle(.mint)
                            }.padding(.horizontal, 7).frame(minHeight: 42)
                                .background(.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                        }.buttonStyle(.plain).accessibilityIdentifier("sleep-score-details")
                    }
                    if score == nil && !isExample {
                        Text("Score needs 3 hours and 90% stage coverage.").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if !compact {
                    if let wake {
                        let stage = bands.first { $0.start <= wake && wake < $0.end }
                        Label(stage.map { "Alarm · " + $0.stage } ?? "Alarm · stage unknown", systemImage: "bell.fill")
                            .font(.caption)
                    }
                    if zip(bands, bands.dropFirst()).contains(where: { $0.end < $1.start }) {
                        Text("Blank spans have no clear stage reading.").font(.caption2).foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                        ForEach(labels.indices.reversed(), id: \.self) { i in
                            let stage = labels[i]
                            Button { selected = selected == stage ? nil : stage } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 3) {
                                        Circle().fill(colors[i]).frame(width: 6, height: 6)
                                        Text(stage).font(.caption2)
                                    }
                                    Text(sleepTime(totals[stage] ?? 0)).font(.caption.bold()).monospacedDigit()
                                }.frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                                .padding(.leading, 5).background(colors[i].opacity(selected == stage ? 0.28 : 0.1),
                                                                 in: RoundedRectangle(cornerRadius: 7))
                            }.buttonStyle(.plain).accessibilityLabel(stage + ", " + sleepTime(totals[stage] ?? 0))
                                .accessibilityHint("Highlight this stage and read its meaning")
                                .accessibilityIdentifier("stage-" + stage)
                        }
                    }
                    if let selected, selected != "Awake", asleep > 0 {
                        let share = ((totals[selected] ?? 0) / asleep).formatted(.percent.precision(.fractionLength(0)))
                        Text(share + " of " + sleepTime(asleep) + " asleep").font(.caption.bold())
                            .accessibilityIdentifier("stage-share")
                    }
                    Text(selected.flatMap { labels.firstIndex(of: $0) }.map { explanations[$0] } ?? "Tap a stage to highlight it.")
                        .font(.caption2).foregroundStyle(.secondary).accessibilityIdentifier("stage-explanation")
                }
            }
        }
    }
}

private struct StageTracePlot: View {
    let bands: [SleepBand]
    let wake: Date?
    let domain: ClosedRange<Date>
    let compact: Bool
    let selected: String?
    private let labels = StageChart.names
    private let colors = StageChart.palette

    var body: some View {
        if compact {
            chart.chartXScale(domain: domain)
                .chartBackground { proxy in roundedTrace(proxy) }
        } else {
            chart
                .chartXScale(domain: domain, range: .plotDimension(padding: 8))
                .chartOverlay { proxy in roundedTrace(proxy) }
        }
    }

    private var chart: some View {
        Chart {
            // Native chart marks expose the exact intervals to VoiceOver.
            ForEach(bands.filter { $0.start < domain.upperBound && $0.end > domain.lowerBound }) { band in
                if let i = labels.firstIndex(of: band.stage) {
                    RuleMark(xStart: .value("Start", max(domain.lowerBound, band.start)),
                             xEnd: .value("End", min(domain.upperBound, band.end)),
                             y: .value("Stage", i))
                        .foregroundStyle(Color.clear)
                        .accessibilityLabel(band.stage)
                }
            }
            if let wake, domain.contains(wake) {
                RuleMark(x: .value("Alarm", wake)).foregroundStyle(.primary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
            }
        }
        .chartYScale(domain: compact ? -0.6...3.6 : -0.85...3.85)
        .chartYAxis {
            AxisMarks(position: .leading, values: compact ? [0, 3] : [0, 1, 2, 3]) { mark in
                AxisGridLine().foregroundStyle(Color.secondary.opacity(0.22))
                if let i = mark.as(Int.self) { AxisValueLabel { Text(labels[i]).font(.caption2) } }
            }
        }
        .chartXAxis(.hidden)
    }

    // Keep transitions centered on the actual boundary. Each shoulder uses at
    // most one third of either neighbor so even a short stage retains a plateau.
    private func roundedTrace(_ proxy: ChartProxy) -> some View {
        GeometryReader { geometry in
            if let frame = proxy.plotFrame {
                let plot = geometry[frame]
                Canvas { context, size in
                    if !compact {
                        guard let left = proxy.position(forX: domain.lowerBound),
                              let right = proxy.position(forX: domain.upperBound) else { return }
                        context.clip(to: Path(CGRect(x: left - 2, y: 0, width: right - left + 4, height: size.height)))
                    }
                    struct Strip {
                        let band: SleepBand
                        let x0, x1, y: CGFloat
                        let color: Color
                        var width: CGFloat { x1 - x0 }
                    }
                    let strips: [Strip] = bands.compactMap { band in
                        guard let i = labels.firstIndex(of: band.stage),
                              let x0 = proxy.position(forX: band.start), let x1 = proxy.position(forX: band.end),
                              let y = proxy.position(forY: i) else { return nil }
                        return Strip(band: band, x0: x0, x1: x1, y: y, color: colors[i])
                    }
                    func shoulder(_ left: Strip, _ right: Strip) -> CGFloat {
                        guard left.band.end == right.band.start else { return 0 }
                        return min(compact ? 3 : 8, min(left.width, right.width) / 3)
                    }
                    for (index, strip) in strips.enumerated() {
                        guard strip.band.end >= domain.lowerBound && strip.band.start <= domain.upperBound else { continue }
                        let previous = index > 0 ? strips[index - 1] : strip
                        let next = index + 1 < strips.count ? strips[index + 1] : strip
                        let lead = shoulder(previous, strip)
                        let trail = shoulder(strip, next)
                        var path = Path()
                        path.move(to: CGPoint(x: strip.x0, y: lead > 0 ? (previous.y + strip.y) / 2 : strip.y))
                        if lead > 0 {
                            path.addQuadCurve(to: CGPoint(x: strip.x0 + lead, y: strip.y),
                                              control: CGPoint(x: strip.x0 + lead / 2, y: strip.y))
                        }
                        path.addLine(to: CGPoint(x: strip.x1 - trail, y: strip.y))
                        if trail > 0 {
                            path.addQuadCurve(to: CGPoint(x: strip.x1, y: (strip.y + next.y) / 2),
                                              control: CGPoint(x: strip.x1 - trail / 2, y: strip.y))
                        }
                        let color = strip.color.opacity(selected == nil || selected == strip.band.stage ? 1 : 0.25)
                        context.stroke(path, with: .color(color),
                                       style: StrokeStyle(lineWidth: compact ? 2 : 4, lineCap: compact ? .butt : .round, lineJoin: .round))
                    }
                    // Keep subpixel peaks legible at full-night scale, centered at the recorded time.
                    if !compact {
                        for strip in strips where strip.width < 3 && strip.band.end > domain.lowerBound && strip.band.start < domain.upperBound {
                            let color = strip.color.opacity(selected == nil || selected == strip.band.stage ? 1 : 0.25)
                            let dot = CGRect(x: (strip.x0 + strip.x1) / 2 - 1.75, y: strip.y - 1.75, width: 3.5, height: 3.5)
                            context.fill(Path(ellipseIn: dot), with: .color(color))
                        }
                    }
                }
                .frame(width: plot.width, height: plot.height)
                .position(x: plot.midX, y: plot.midY)
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

private struct DetailedStageTimeline: View {
    let bands: [SleepBand]
    let wake: Date?
    let domain: ClosedRange<Date>
    let selected: String?
    let isExample: Bool
    @State private var zoomed = false
    @State private var page: Int? = 0
    @ScaledMetric(relativeTo: .caption2) private var scaledPlotHeight: CGFloat = 98
    // Keep all four lanes in view above the score on the smaller Series 7.
    private var plotHeight: CGFloat { min(scaledPlotHeight, 112) }

    private var duration: TimeInterval { domain.upperBound.timeIntervalSince(domain.lowerBound) }
    private var pageLength: TimeInterval { min(3600, duration / 2) }
    private var pageCount: Int { pageLength > 0 ? Int(ceil(duration / pageLength)) : 1 }
    private func range(at index: Int) -> ClosedRange<Date> {
        let start = domain.lowerBound.addingTimeInterval(Double(index) * pageLength)
        return start...min(start.addingTimeInterval(pageLength), domain.upperBound)
    }

    var body: some View {
        VStack(spacing: 2) {
            if zoomed {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(0..<pageCount, id: \.self) { index in
                            plot(range(at: index)).containerRelativeFrame(.horizontal).id(index)
                        }
                    }.scrollTargetLayout()
                }
                .frame(height: plotHeight)
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $page)
                .accessibilityIdentifier("stage-scroll")
            } else {
                plot(domain).accessibilityIdentifier("stage-overview")
            }
            let index = min(max(page ?? 0, 0), pageCount - 1)
            let visible = zoomed ? range(at: index) : domain
            HStack(spacing: 2) {
                Text(time(visible.lowerBound, start: true))
                Spacer(minLength: 1)
                Text(time(visible.upperBound, start: false))
            }
            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("stage-range")
            if duration >= 120 {
                HStack(spacing: 2) {
                    if zoomed { step(-1, from: index) }
                    Button {
                        page = 0
                        zoomed.toggle()
                    } label: {
                        Label(zoomed ? "Full view" : "Zoom in", systemImage: zoomed ? "minus.magnifyingglass" : "plus.magnifyingglass")
                            .font(.caption2.weight(.medium)).frame(maxWidth: .infinity, minHeight: 30)
                    }
                    .buttonStyle(.plain).foregroundStyle(.mint)
                    .accessibilityIdentifier("stage-zoom")
                    if zoomed { step(1, from: index) }
                }
            }
        }.padding(.horizontal, 3)
    }

    private func plot(_ range: ClosedRange<Date>) -> some View {
        StageTracePlot(bands: bands, wake: wake, domain: range, compact: false, selected: selected)
            .frame(height: plotHeight)
    }

    private func time(_ date: Date, start: Bool) -> String {
        guard isExample else { return date.formatted(date: .omitted, time: .shortened) }
        guard zoomed else { return start ? "Earlier" : "Later" }
        return "+" + sleepTime(date.timeIntervalSince(domain.lowerBound))
    }

    private func step(_ direction: Int, from index: Int) -> some View {
        let target = index + direction
        return Button { page = target } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.caption).frame(width: 32, height: 32)
        }
        .buttonStyle(.plain)
        .disabled(!(0..<pageCount).contains(target))
        .accessibilityLabel(direction < 0 ? "Earlier stages" : "Later stages")
        .accessibilityIdentifier(direction < 0 ? "stage-earlier" : "stage-later")
    }
}
