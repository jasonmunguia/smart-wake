import SwiftUI
import WatchKit
import HealthKit
import AVFAudio

final class Alarm: NSObject, ObservableObject, WKExtendedRuntimeSessionDelegate, AVAudioPlayerDelegate {
    static let shared = Alarm()
    @Published private(set) var nights: [Night] = []
    @Published var notice = ""
    @Published private(set) var windows: [WakeWindow] = []
    private let windowsKey = "smartwake.windows.v1"
    private let key = "wakewindow.trial.v1"
    private let health = HKHealthStore()
    private let sleep = HKCategoryType(.sleepAnalysis)
    private let heartRate = HKQuantityType(.heartRate)
    @Published var alarmSound = UserDefaults.standard.object(forKey: "smartwake.alarmSound") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(alarmSound, forKey: "smartwake.alarmSound")
            if !alarmSound { stopChime() }
        }
    }
    private var chime: AVAudioPlayer?
    private var soundRequest: UUID?

    func playChime(repeats: Int, for night: Night? = nil) {
        guard alarmSound else { return }
        let request = UUID()
        soundRequest = request
        let audio = AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.playback, mode: .default, policy: .default, options: [.mixWithOthers])
            audio.activate(options: []) { active, error in
                DispatchQueue.main.async {
                    guard self.soundRequest == request else {
                        if active && self.soundRequest == nil { try? audio.setActive(false) }
                        return
                    }
                    var started = false
                    do {
                        if let error { throw error }
                        if active, let url = Bundle.main.url(forResource: "WakeChime", withExtension: "wav") {
                            let player = try AVAudioPlayer(contentsOf: url)
                            player.numberOfLoops = repeats
                            player.delegate = self
                            self.chime = player
                            started = player.play()
                        }
                    } catch {
                        #if DEBUG
                        print("Chime activation or playback failed:", error)
                        #endif
                    }
                    self.recordSound(started, for: night)
                    if !started { self.stopChime() }
                }
            }
        } catch {
            #if DEBUG
            print("Chime category failed:", error)
            #endif
            recordSound(false, for: night)
            stopChime()
        }
    }

    private func recordSound(_ started: Bool, for night: Night?) {
        if let night { update(night.id) { $0.chimeStarted = started } }
        #if DEBUG
        print("Chime started = " + String(started)); fflush(stdout)
        #endif
    }
    private func stopChime() {
        guard soundRequest != nil else { return }
        soundRequest = nil
        chime?.stop()
        chime = nil
        try? AVAudioSession.sharedInstance().setActive(false)
    }
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard chime === player else { return }
        stopChime()
        #if DEBUG
        print("Chime playback finished, success = " + String(flag)); fflush(stdout)
        #endif
    }
    @Published private(set) var healthConnection = HealthConnection.needsConnection
    @Published private(set) var recentSleep: [SleepBand] = []
    private var pulseQuery: HKAnchoredObjectQuery?
    private var pulseSamples: [UUID: HKQuantitySample] = [:]
    private var pulseQueryReturned = false
    private var stageQuery: HKAnchoredObjectQuery?
    private var stages: [UUID: HKCategorySample] = [:]
    private var latestStage: StageEstimate?
    private var eligibilityTimer: Timer?
    @Published private(set) var diagnostics: [Night] = []
    private let diagnosticsKey = "smartwake.measurements.v1"
    #if DEBUG
    private var requestedDaytimeTest = ProcessInfo.processInfo.arguments.contains("SmartWakeDaytimeTest")

    func startRequestedDaytimeTest() {
        guard requestedDaytimeTest else { return }
        requestedDaytimeTest = false
        if current?.diagnostic == "2-minute test", current?.fired != nil, current?.closed == false { finish("Completed daytime test") }
        startMeasurement(baseline: false)
    }
    #endif

    func battery() -> Int? {
        let watch = WKInterfaceDevice.current()
        watch.isBatteryMonitoringEnabled = true
        let level = watch.batteryLevel
        return (0...1).contains(level) ? Int((level * 100).rounded()) : nil
    }
    @MainActor
    func checkHealth(requestAccess: Bool = false, enabling window: WakeWindow? = nil) async {
        guard healthConnection != .checking else { return }
        healthConnection = .checking
        guard HKHealthStore.isHealthDataAvailable() else {
            recentSleep = []
            healthConnection = .unavailable("Health data is unavailable on this watch.")
            return
        }
        do {
            let types: Set<HKObjectType> = [sleep, heartRate]
            if requestAccess {
                try await health.requestAuthorization(toShare: [], read: types)
            } else if try await health.statusForAuthorizationRequest(toShare: [], read: types) != .unnecessary {
                recentSleep = []
                healthConnection = .needsConnection
                return
            }
            let now = Date()
            let pulseRange = HKQuery.predicateForSamples(withStart: now.addingTimeInterval(-15 * 60), end: now, options: .strictEndDate)
            let pulseQuery = HKSampleQueryDescriptor(predicates: [.quantitySample(type: heartRate, predicate: pulseRange)], sortDescriptors: [])
            async let pulse = pulseQuery.result(for: health)
            async let bands = stageTimeline(from: now.addingTimeInterval(-30 * 86400), to: now)
            let (pulseSamples, availableBands) = try await (pulse, bands)
            recentSleep = SleepBand.latestEpisode(in: availableBands)
            let hasPulse = pulseSamples.contains { Self.isWatchSample($0) && $0.endDate >= Date().addingTimeInterval(-900) }
            healthConnection = .readings(sleep: !recentSleep.isEmpty, recentPulse: hasPulse)
            if healthConnection.canArm, let window, windows.contains(window) {
                if WKApplication.shared().applicationState == .active { arm(window) }
                else { notice = "Open Smart Wake and switch on the window again." }
            }
        } catch {
            recentSleep = []
            healthConnection = .unavailable(error.localizedDescription)
        }
    }
    private var timer: Timer?
    private var session: WKExtendedRuntimeSession?
    private var unreadable = false
    override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: diagnosticsKey) {
            do { diagnostics = try JSONDecoder().decode([Night].self, from: data) }
            catch { unreadable = true; notice = "Saved measurements could not be read." }
        }
        if let data = UserDefaults.standard.data(forKey: key) {
            do { nights = try JSONDecoder().decode([Night].self, from: data) }
            catch { unreadable = true; notice = "Saved trial could not be read. Scheduling paused." }
        }
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: windowsKey) {
            do { windows = try JSONDecoder().decode([WakeWindow].self, from: data) }
            catch { unreadable = true; notice = "Saved windows could not be read." }
        } else {
            let window = WakeWindow(start: defaults.object(forKey: "earlyMinutes") as? Int ?? 425,
                                    end: defaults.object(forKey: "lateMinutes") as? Int ?? 450)
            windows = [window]
            if !unreadable, let i = nights.indices.last, !nights[i].closed {
                let cal = Calendar.current
                windows[0].start = cal.component(.hour, from: nights[i].earliest)*60 + cal.component(.minute, from: nights[i].earliest)
                windows[0].end = cal.component(.hour, from: nights[i].latest)*60 + cal.component(.minute, from: nights[i].latest)
                nights[i].windowID = window.id
                save()
            }
            persistWindows()
        }
    }
    var current: Night? {
        if let test = diagnostics.last, !test.closed { return test }
        return nights.last
    }
    func startMeasurement(baseline: Bool) {
        guard !unreadable, session == nil, current?.closed != false else { return }
        let now = Date()
        let deadline = now.addingTimeInterval(120)
        let test = Night(block: -1, arm: .fixed, earliest: now, latest: deadline,
                         allowance: 0, armedAt: now, batteryStart: battery(),
                         diagnostic: baseline ? "Battery baseline" : "2-minute test")
        diagnostics.append(test)
        save()
        notice = baseline ? "Record the end level here when you wake. Use your usual alarm." : "Lower your wrist. Expect a tap in two minutes."
        if !baseline { schedule(at: deadline.addingTimeInterval(-30)) }
        #if DEBUG
        if !baseline { print("Daytime test scheduled. Deadline \(deadline.ISO8601Format())."); fflush(stdout) }
        #endif
    }
    func endBaseline() {
        guard let n = current, n.diagnostic == "Battery baseline" else { return }
        update(n.id) { $0.batteryEnd = battery(); $0.batteryEndAt = Date(); $0.closed = true }
        notice = "Battery baseline saved."
    }
    func update(_ id: UUID, _ change: (inout Night) -> Void) {
        if let index = diagnostics.firstIndex(where: { $0.id == id }) {
            change(&diagnostics[index])
            save()
            return
        }
        guard let index = nights.firstIndex(where: { $0.id == id }) else { return }
        change(&nights[index])
        save()
    }
    private func save() {
        if let data = try? JSONEncoder().encode(diagnostics) { UserDefaults.standard.set(data, forKey: diagnosticsKey) }
        if let data = try? JSONEncoder().encode(nights) { UserDefaults.standard.set(data, forKey: key) }
    }
    private func persistWindows() {
        if let data = try? JSONEncoder().encode(windows) { UserDefaults.standard.set(data, forKey: windowsKey) }
    }
    func saveWindow(_ window: WakeWindow) {
        guard !unreadable, !isOn(window) else { return }
        if let index = windows.firstIndex(where: { $0.id == window.id }) { windows[index] = window }
        else { windows.append(window) }
        persistWindows()
    }
    func removeWindow(_ window: WakeWindow) {
        guard !unreadable, !isOn(window) else { return }
        windows.removeAll { $0.id == window.id }
        persistWindows()
    }
    func isOn(_ window: WakeWindow) -> Bool {
        current?.windowID == window.id && current?.closed == false
    }
    @MainActor func setWindow(_ window: WakeWindow, enabled: Bool) {
        guard enabled != isOn(window) else { return }
        if enabled {
            guard healthConnection.canArm else { return }
            Task { await checkHealth(enabling: window) }
        }
        else {
            let benchmark = current?.arm == .benchmark
            finish("Switched off")
            notice = benchmark ? "Turn off the separate AutoSleep alarm too." : ""
        }
    }
    private func arm(_ window: WakeWindow) {
        guard healthConnection.canArm, !unreadable, session == nil, current?.closed != false,
              let (early, late) = Trial.bounds(from: window.start, to: window.end, now: Date()) else {
            notice = "Choose a future window 1–28 minutes wide and finish the last night."
            return
        }
        let previous = nights.last
        let reuse = previous?.reason == "Switched off" && previous?.fired == nil && (previous?.latest ?? .distantPast) > Date()
        var history = nights
        if reuse { history.removeLast() }
        let (block, remaining) = Trial.next(history)
        guard let arm = (reuse ? previous?.arm : remaining.randomElement()) else { return }
        let night = Night(block: block, arm: arm, earliest: early, latest: late,
                          allowance: Trial.allowance(history, window: Int(late.timeIntervalSince(early)/60)),
                          windowID: window.id, armedAt: Date(), batteryStart: battery())
        nights = history + [night]
        save()
        if arm == .benchmark {
            notice = "Set AutoSleep Light Sleep to this window. Turn Arousal off. Log its wake time afterward."
            return
        }
        notice = "Window saved. Keep a Clock alarm at your deadline."
        schedule(at: arm == .fixed ? late.addingTimeInterval(-30) : early)
    }
    private func schedule(at date: Date) {
        let object = WKExtendedRuntimeSession()
        session = object
        object.delegate = self
        object.start(at: date)
    }
    func restore(_ object: WKExtendedRuntimeSession) {
        guard let n = current, !n.closed, n.arm != .benchmark else {
            object.delegate = self
            return
        }
        session = object
        object.delegate = self
        if object.state == .running { begin(object) }
    }
    func extendedRuntimeSessionDidStart(_ object: WKExtendedRuntimeSession) { begin(object) }
    private func begin(_ object: WKExtendedRuntimeSession) {
        guard object === session, timer == nil, let n = current, !n.closed,
              n.arm != .benchmark, n.fired == nil else { return }
        #if DEBUG
        if n.diagnostic == "2-minute test" { print("Daytime test runtime started."); fflush(stdout) }
        #endif
        if Date() > n.latest.addingTimeInterval(60) { finish("Missed window"); return }
        let now = Date()
        if now >= n.latest { tick(); return }
        timer = Timer.scheduledTimer(withTimeInterval: n.latest.timeIntervalSince(now), repeats: false) { [weak self] _ in self?.tick() }
        let pulseStart = now.addingTimeInterval(-5400)
        observePulse(object, since: n.diagnostic == nil ? max(n.armedAt ?? pulseStart, pulseStart) : pulseStart)
        if n.arm == .adaptive {
            let eligible = n.latest.addingTimeInterval(-Double(n.allowance) * 60)
            if eligible > now && eligible < n.latest {
                eligibilityTimer = Timer.scheduledTimer(withTimeInterval: eligible.timeIntervalSince(now), repeats: false) { [weak self] _ in self?.tick() }
            }
            observeStages(object, since: n.armedAt ?? now)
        }
    }
    private func stopSampling() {
        if let query = pulseQuery { health.stop(query); pulseQuery = nil }
        pulseSamples.removeAll()
        pulseQueryReturned = false
        if let query = stageQuery { health.stop(query); stageQuery = nil }
        stages.removeAll()
        latestStage = nil
        eligibilityTimer?.invalidate()
        eligibilityTimer = nil
        timer?.invalidate()
        timer = nil
    }
    private func tick() {
        let now = Date()
        guard let object = session, object.state == .running, let n = current else { return }
        if now > n.latest.addingTimeInterval(60) { finish("Missed window"); return }
        let core = latestStage?.permitsEarlyWake(at: now) ?? false
        guard let why = Trigger.decide(n, at: now, core: core) else { return }
        let requested = Date()
        object.notifyUser(hapticType: .notification, repeatHandler: nil)
        playChime(repeats: 2, for: n)
        #if DEBUG
        if n.diagnostic == "2-minute test" {
            print("Daytime test requested wrist alert \(requested.timeIntervalSince(n.latest)) seconds from deadline.")
            fflush(stdout)
        }
        #endif
        let unit = HKUnit.count().unitDivided(by: .minute())
        let readings = pulseSamples.values.map { ($0.endDate, $0.quantity.doubleValue(for: unit)) }
        let snapshot = pulseQueryReturned ? PulseSnapshot.measure(readings, at: requested) : nil
        stopSampling()
        update(n.id) {
            $0.fired = requested; $0.reason = why.rawValue; $0.batteryEnd = battery(); $0.batteryEndAt = requested
            $0.pulseAtAlarm = snapshot
        }
    }
    private func observePulse(_ object: WKExtendedRuntimeSession, since start: Date) {
        let range = HKQuery.predicateForSamples(withStart: start, end: nil, options: .strictStartDate)
        let receive: (HKAnchoredObjectQuery, [HKSample]?, [HKDeletedObject]?, HKQueryAnchor?, Error?) -> Void = { [weak self] query, samples, deleted, _, error in
            DispatchQueue.main.async {
                guard let self, self.pulseQuery === query, self.session === object else { return }
                self.pulseQueryReturned = error == nil
                if error != nil { self.pulseSamples.removeAll(); return }
                let now = Date()
                for sample in samples as? [HKQuantitySample] ?? [] where Self.isWatchSample(sample) && sample.endDate <= now {
                    self.pulseSamples[sample.uuid] = sample
                }
                for item in deleted ?? [] { self.pulseSamples.removeValue(forKey: item.uuid) }
            }
        }
        let query = HKAnchoredObjectQuery(type: heartRate, predicate: range, anchor: nil, limit: HKObjectQueryNoLimit, resultsHandler: receive)
        query.updateHandler = receive
        pulseQuery = query
        health.execute(query)
    }
    private func observeStages(_ object: WKExtendedRuntimeSession, since start: Date) {
        let range = HKQuery.predicateForSamples(withStart: start, end: nil)
        let receive: (HKAnchoredObjectQuery, [HKSample]?, [HKDeletedObject]?, HKQueryAnchor?, Error?) -> Void = { [weak self] query, samples, deleted, _, error in
            DispatchQueue.main.async {
                guard let self, self.stageQuery === query, self.session === object, let n = self.current else { return }
                let now = Date()
                if let error {
                    self.stages.removeAll()
                    self.latestStage = nil
                    self.update(n.id) { $0.stageError = error.localizedDescription }
                    return
                }
                for sample in samples as? [HKCategorySample] ?? [] where Self.isWatchStage(sample) && sample.endDate <= now {
                    self.stages[sample.uuid] = sample
                }
                for item in deleted ?? [] { self.stages.removeValue(forKey: item.uuid) }
                let bands = self.stages.values.compactMap(Self.sleepBand)
                let clean = SleepBand.timeline(bands, from: start, to: now)
                let intervals = clean.filter { $0.stage != "Awake" }.map { DateInterval(start: $0.start, end: $0.end) }
                let episode = SleepEpisode.current(intervals: intervals, since: start, at: now)
                let end = self.stages.values.map(\.endDate).max()
                self.latestStage = StageEstimate.latest(in: clean, lastSampleEnd: end)
                self.update(n.id) {
                    $0.stageReads = ($0.stageReads ?? 0) + 1
                    if let end { $0.freshestStageSeconds = min($0.freshestStageSeconds ?? .infinity, now.timeIntervalSince(end)) }
                    $0.estimatedOnset = episode?.onset
                    $0.observedSleepMinutes = episode?.minutes
                }
                self.tick()
            }
        }
        let query = HKAnchoredObjectQuery(type: sleep, predicate: range, anchor: nil, limit: HKObjectQueryNoLimit, resultsHandler: receive)
        query.updateHandler = receive
        stageQuery = query
        health.execute(query)
    }
    func timeline(for night: Night) async throws -> [SleepBand] {
        guard let fired = night.fired else { return [] }
        let start = night.armedAt ?? night.earliest.addingTimeInterval(-12 * 3600)
        let end = min(Date(), fired.addingTimeInterval(5 * 60))
        return try await stageTimeline(from: start, to: end)
    }
    private func stageTimeline(from start: Date, to end: Date) async throws -> [SleepBand] {
        guard start < end else { return [] }
        let range = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKSampleQueryDescriptor(predicates: [.categorySample(type: sleep, predicate: range)], sortDescriptors: [])
        let samples = try await descriptor.result(for: health)
        return SleepBand.timeline(samples.compactMap(Self.sleepBand), from: start, to: end).filter { $0.stage != "Asleep" }
    }
    private static func sleepBand(_ sample: HKCategorySample) -> SleepBand? {
        let names: [HKCategoryValueSleepAnalysis: String] = [.awake: "Awake", .asleepREM: "REM", .asleepCore: "Core", .asleepDeep: "Deep", .asleepUnspecified: "Asleep"]
        guard isWatchStage(sample), let value = HKCategoryValueSleepAnalysis(rawValue: sample.value), let stage = names[value] else { return nil }
        return SleepBand(start: sample.startDate, end: sample.endDate, stage: stage)
    }
    private static func isWatchSample(_ sample: HKSample) -> Bool {
        (sample.sourceRevision.productType ?? "").hasPrefix("Watch") &&
            sample.sourceRevision.source.bundleIdentifier.hasPrefix("com.apple.") &&
            (sample.metadata?[HKMetadataKeyWasUserEntered] as? Bool) != true
    }
    private static func isWatchStage(_ sample: HKCategorySample) -> Bool {
        isWatchSample(sample) && sample.value != HKCategoryValueSleepAnalysis.inBed.rawValue
    }
    func finish(_ reason: String) {
        stopChime()
        stopSampling()
        if let n = current { update(n.id) { $0.closed = true; if $0.reason == nil { $0.reason = reason } } }
        let old = session
        session = nil
        old?.invalidate()
    }
    func extendedRuntimeSessionWillExpire(_ object: WKExtendedRuntimeSession) {
        if object === session { tick() }
    }
    func extendedRuntimeSession(_ object: WKExtendedRuntimeSession, didInvalidateWith reason: WKExtendedRuntimeSessionInvalidationReason, error: Error?) {
        guard session === object else { return }
        stopChime()
        stopSampling()
        session = nil
        if let n = current {
            update(n.id) { $0.closed = true; if $0.fired == nil { $0.reason = error?.localizedDescription ?? "Session ended before alarm" } }
            notice = error?.localizedDescription ?? ""
        }
    }
}

final class Delegate: NSObject, WKApplicationDelegate {
    func handle(_ extendedRuntimeSession: WKExtendedRuntimeSession) { Alarm.shared.restore(extendedRuntimeSession) }
}
