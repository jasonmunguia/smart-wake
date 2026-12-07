import SwiftUI
import WatchKit
import HealthKit
import UserNotifications

final class Alarm: NSObject, ObservableObject, WKExtendedRuntimeSessionDelegate {
    static let shared = Alarm()
    @Published private(set) var nights: [Night] = []
    @Published var notice = ""
    @Published private(set) var windows: [WakeWindow] = []
    private let windowsKey = "smartwake.windows.v1"
    private let key = "wakewindow.trial.v1"
    private let firstNightConfirmationKey = "smartwake.firstNightSleepConfirmation"
    private let confirmedSleepAccessKey = "smartwake.confirmedSleepAccess"
    private let health = HKHealthStore()
    private let sleep = HKCategoryType(.sleepAnalysis)
    private let heartRate = HKQuantityType(.heartRate)
    @Published var alarmSound = UserDefaults.standard.object(forKey: "smartwake.alarmSound") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(alarmSound, forKey: "smartwake.alarmSound")
        }
    }
    @Published private(set) var audibleNotificationsReady = false

    @MainActor @discardableResult
    func checkSoundPermission(prompt: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        var settings = await center.notificationSettings()
        if prompt && settings.authorizationStatus == .notDetermined {
            do { _ = try await center.requestAuthorization(options: [.alert, .sound]) }
            catch { notice = error.localizedDescription }
            settings = await center.notificationSettings()
        }
        audibleNotificationsReady = settings.authorizationStatus == .authorized && settings.soundSetting == .enabled
        if prompt && !audibleNotificationsReady { notice = "Allow notifications and sounds for Smart Wake in Settings." }
        return audibleNotificationsReady
    }

    private func requestAlarmSound(for night: Night) {
        guard alarmSound else { return }
        Task { @MainActor in
            let available = await checkSoundPermission(prompt: false)
            guard alarmSound, current?.id == night.id, current?.closed == false else { return }
            var submitted = false
            if available {
                let content = UNMutableNotificationContent()
                content.title = "Smart Wake"
                content.body = night.diagnostic?.hasSuffix("-minute test") == true ? "Daytime alarm test." : "Time to wake up."
                content.sound = .default
                do {
                    try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: night.id.uuidString, content: content, trigger: nil))
                    submitted = true
                } catch { notice = "Alarm sound unavailable." }
            }
            update(night.id) { $0.soundNotificationRequested = submitted }
            #if DEBUG
            print("Watch accepted sound notification = " + String(submitted)); fflush(stdout)
            #endif
        }
    }

    @Published private(set) var checkingHealth = false
    @Published private(set) var sleepAndHeartGrantsKnown = false
    @Published private(set) var sleepConfirmedByUser = false
    @Published private(set) var healthDataPaused = UserDefaults.standard.bool(forKey: "smartwake.healthDataPaused")
    @Published private(set) var showHealthRecovery = false
    private var healthRevision = 0
    var healthSwitchOn: Bool {
        !healthDataPaused && healthConnection.accessSwitchOn(bothGrantsKnown: sleepAndHeartGrantsKnown, sleepConfirmedByUser: sleepConfirmedByUser)
    }
    @Published private(set) var healthConnection = HealthConnection.needsConnection
    @Published private(set) var recentSleepDay: RecordedSleepDay?
    private var wristObserver: WristObserver?
    private var wristNightID: UUID?
    private var wristStart: Date?
    private var wristIssue: String?
    private var wristReadings: [WristStageReading] = []
    private var pulseQuery: HKAnchoredObjectQuery?
    private var pulseSamples: [UUID: HKQuantitySample] = [:]
    private var pulseQueryReturned = false
    private var stageQuery: HKAnchoredObjectQuery?
    private var stages: [UUID: HKCategorySample] = [:]
    private var latestStage: StageEstimate?
    private var missingStage: WakeSignal = .waiting
    private var eligibilityTimer: Timer?
    @Published private(set) var diagnostics: [Night] = []
    private let diagnosticsKey = "smartwake.measurements.v1"
    #if DEBUG
    private var requestedDaytimeTest = ProcessInfo.processInfo.arguments.contains("SmartWakeDaytimeTest")

    func startRequestedDaytimeTest() {
        guard requestedDaytimeTest else { return }
        requestedDaytimeTest = false
        if current?.diagnostic?.hasSuffix("-minute test") == true, current?.fired != nil, current?.closed == false { finish("Completed daytime test") }
        Task { @MainActor in
            if ProcessInfo.processInfo.arguments.contains("SmartWakeSoundTest") {
                guard await checkSoundPermission(prompt: true) else {
                    print("Sound test needs notification permission."); fflush(stdout)
                    return
                }
            }
            let minutes = ProcessInfo.processInfo.arguments.contains("SmartWakeOneMinute") ? 1 : 2
            startDaytimeTest(minutes: minutes)
        }
    }
    #endif

    func battery() -> Int? {
        let watch = WKInterfaceDevice.current()
        watch.isBatteryMonitoringEnabled = true
        let level = watch.batteryLevel
        return (0...1).contains(level) ? Int((level * 100).rounded()) : nil
    }
    @MainActor func confirmFirstNightSleepAccess() {
        guard healthConnection == .readings(sleep: false, heart: true) else { return }
        UserDefaults.standard.set(true, forKey: confirmedSleepAccessKey)
        sleepConfirmedByUser = true
        UserDefaults.standard.set(Date(), forKey: firstNightConfirmationKey)
        healthConnection = .firstNight
    }

    @MainActor func clearSleepConfirmation() {
        UserDefaults.standard.removeObject(forKey: confirmedSleepAccessKey)
        UserDefaults.standard.removeObject(forKey: firstNightConfirmationKey)
        sleepConfirmedByUser = false
        if healthConnection == .firstNight { healthConnection = .readings(sleep: false, heart: true) }
    }

    @Published private(set) var requestingHealthAccess = false
    @MainActor private var healthReadTask: Task<Void, Never>?

    @MainActor func setHealthDataEnabled(_ enabled: Bool) async {
        guard !requestingHealthAccess else { return }
        showHealthRecovery = false
        if !enabled {
            healthDataPaused = true
            UserDefaults.standard.set(true, forKey: "smartwake.healthDataPaused")
            healthRevision += 1
            healthReadTask?.cancel()
            stopHealthSampling()
            recentSleepDay = nil
            sleepAndHeartGrantsKnown = false
            healthConnection = .needsConnection
            if let night = current, !night.closed, night.fired == nil, night.arm == .adaptive {
                update(night.id) { $0.healthWasPaused = true }
            }
            return
        }

        requestingHealthAccess = true
        defer { requestingHealthAccess = false }
        healthDataPaused = false
        UserDefaults.standard.set(false, forKey: "smartwake.healthDataPaused")
        guard HKHealthStore.isHealthDataAvailable() else {
            await checkHealth()
            return
        }
        do {
            let types: Set<HKObjectType> = [sleep, heartRate]
            // Let HealthKit present any outstanding choices directly from this user action.
            try await health.requestAuthorization(toShare: [], read: types)
            await checkHealth(afterPermissionChange: true)
            if case .readings = healthConnection { showHealthRecovery = !healthSwitchOn }
            if healthSwitchOn, let object = session, object.state == .running,
               let night = current, !night.closed, night.fired == nil, Date() < night.latest {
                startHealthSampling(object, for: night)
            }
        } catch {
            if (error as? HKError)?.code != .errorUserCanceled { notice = error.localizedDescription }
            await checkHealth(afterPermissionChange: true)
        }
    }

    @MainActor func checkHealth(enabling window: WakeWindow? = nil, afterPermissionChange: Bool = false) async {
        let revision = healthRevision
        if afterPermissionChange { await healthReadTask?.value }
        guard !healthDataPaused, revision == healthRevision else { return }
        if healthReadTask == nil {
            checkingHealth = true
            healthReadTask = Task { @MainActor in
                await refreshHealthReadings()
                checkingHealth = false
                healthReadTask = nil
            }
        }
        await healthReadTask?.value
        if let window, revision == healthRevision, !healthDataPaused, healthConnection.canArm, windows.contains(window), !isOn(window) {
            if WKApplication.shared().applicationState == .active { arm(window) }
            else { notice = "Open Smart Wake and switch on the window again." }
        }
    }

    @MainActor private func refreshHealthReadings() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            recentSleepDay = nil
            sleepAndHeartGrantsKnown = false
            healthConnection = .unavailable("Health data is unavailable on this watch.")
            return
        }
        do {
            let types: Set<HKObjectType> = [sleep, heartRate]
            let choicesRecorded = try await health.statusForAuthorizationRequest(toShare: [], read: types) == .unnecessary
            try Task.checkCancellation()
            guard choicesRecorded else {
                recentSleepDay = nil
                sleepAndHeartGrantsKnown = false
                healthConnection = .needsConnection
                return
            }
            let now = Date()
            // Smart Wake only reads Health. A returned record proves that the type is
            // readable, even on a rest day or before the first staged night.
            let sleepCheck = HKSampleQueryDescriptor(predicates: [.categorySample(type: sleep)],
                                                     sortDescriptors: [], limit: 1)
            let heartCheck = HKSampleQueryDescriptor(predicates: [.quantitySample(type: heartRate)],
                                                     sortDescriptors: [], limit: 1)
            async let sleepRecords = sleepCheck.result(for: health)
            async let heartRecords = heartCheck.result(for: health)
            let (readableSleep, readableHeart) = try await (sleepRecords, heartRecords)
            try Task.checkCancellation()
            var knownTypes = Set<HKObjectType>()
            if !readableSleep.isEmpty { knownTypes.insert(sleep) }
            if !readableHeart.isEmpty { knownTypes.insert(heartRate) }
            #if compiler(>=6.4)
            if #available(watchOS 27.0, *), knownTypes != types {
                // HealthKit also exposes a start date for explicitly time-limited grants.
                if let dates = try? await health.earliestAuthorizedSampleDate(for: types) {
                    knownTypes.formUnion(dates.keys)
                }
            }
            #endif
            try Task.checkCancellation()
            sleepAndHeartGrantsKnown = knownTypes == types
            // Once Sleep is directly observable, later checks must rely on fresh evidence.
            if sleepConfirmedByUser && (!readableSleep.isEmpty || !knownTypes.contains(heartRate)) {
                clearSleepConfirmation()
            }
            let confirmedAt = UserDefaults.standard.object(forKey: firstNightConfirmationKey) as? Date
            healthConnection = .checked(sleep: !readableSleep.isEmpty, heart: !readableHeart.isEmpty,
                                        confirmedAt: confirmedAt, now: now, bothGrantsKnown: sleepAndHeartGrantsKnown)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("SmartWakeCheckAccess") {
                print("Health read check: sleep=\(!readableSleep.isEmpty), heart=\(!readableHeart.isEmpty)"); fflush(stdout)
            }
            #endif
            if readableSleep.isEmpty {
                recentSleepDay = nil
            } else {
                let bands = try? await stageTimeline(from: now.addingTimeInterval(-30 * 86400), to: now)
                try Task.checkCancellation()
                recentSleepDay = RecordedSleepDay.latest(in: bands ?? [])
            }
        } catch {
            guard !Task.isCancelled, !healthDataPaused else { return }
            recentSleepDay = nil
            sleepAndHeartGrantsKnown = false
            healthConnection = .unavailable(error.localizedDescription)
        }
    }
    private var timer: Timer?
    private var session: WKExtendedRuntimeSession?
    private var unreadable = false
    override init() {
        super.init()
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: diagnosticsKey) {
            do {
                diagnostics = try JSONDecoder().decode([Night].self, from: data)
                // Older builds left manual readings open until the wearer ended them.
                let openBaselines = diagnostics.indices.filter { diagnostics[$0].isLegacyBatteryBaseline && !diagnostics[$0].closed }
                if !openBaselines.isEmpty {
                    for index in openBaselines { diagnostics[index].closed = true }
                    defaults.set(try JSONEncoder().encode(diagnostics), forKey: diagnosticsKey)
                }
            }
            catch { unreadable = true; notice = "Saved measurements could not be read." }
        }
        if let data = defaults.data(forKey: key) {
            do { nights = try JSONDecoder().decode([Night].self, from: data) }
            catch { unreadable = true; notice = "Saved trial could not be read. Scheduling paused." }
        }
        // Older builds stored the user's confirmation only with first-night setup.
        if defaults.object(forKey: firstNightConfirmationKey) is Date {
            defaults.set(true, forKey: confirmedSleepAccessKey)
        }
        sleepConfirmedByUser = defaults.bool(forKey: confirmedSleepAccessKey)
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
        if let test = diagnostics.last(where: { !$0.isLegacyBatteryBaseline }), !test.closed { return test }
        return nights.last
    }
    func startDaytimeTest(minutes: Int = 2) {
        guard (1...2).contains(minutes) else { return }
        guard !unreadable, session == nil, current?.closed != false else { return }
        let now = Date()
        let deadline = now.addingTimeInterval(Double(minutes * 60))
        let test = Night(block: -1, arm: .fixed, earliest: now, latest: deadline,
                         allowance: 0, armedAt: now, batteryStart: battery(),
                         diagnostic: String(minutes) + "-minute test")
        diagnostics.append(test)
        save()
        notice = "Lower your wrist until the alarm."
        schedule(at: now.addingTimeInterval(2))
        #if DEBUG
        print("Daytime test scheduled. Deadline \(deadline.ISO8601Format())."); fflush(stdout)
        #endif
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
    @discardableResult func saveWindow(_ window: WakeWindow) -> Bool {
        guard !unreadable, !isOn(window), (1...WakeWindow.maximumMinutes).contains(window.minutes),
              (0..<1440).contains(window.start), (0..<1440).contains(window.end) else { return false }
        if let index = windows.firstIndex(where: { $0.id == window.id }) { windows[index] = window }
        else {
            guard healthConnection.canArm else { return false }
            windows.append(window)
        }
        persistWindows()
        return true
    }
    func removeWindow(_ window: WakeWindow) {
        guard !unreadable, !isOn(window) else { return }
        windows.removeAll { $0.id == window.id }
        persistWindows()
    }
    func isOn(_ window: WakeWindow) -> Bool {
        current?.windowID == window.id && current?.closed == false
    }
    var daytimeTestHasRung: Bool {
        current?.diagnostic?.hasSuffix("-minute test") == true && current?.fired != nil && current?.closed == false
    }
    @MainActor func setWindow(_ window: WakeWindow, enabled: Bool) async {
        guard enabled != isOn(window) else { return }
        if enabled {
            guard healthConnection.canArm else { return }
            if daytimeTestHasRung { finish("Completed daytime test") }
            await checkHealth(enabling: window)
        }
        else {
            let benchmark = current?.arm == .benchmark
            finish("Switched off")
            notice = benchmark ? "Turn off the separate AutoSleep alarm too." : ""
        }
    }
    private func arm(_ window: WakeWindow) {
        guard healthConnection.canArm, !unreadable else { return }
        guard session == nil, current?.closed != false else {
            notice = "Finish the active alarm before enabling another."
            return
        }
        guard let (early, late) = Trial.bounds(from: window.start, to: window.end, now: Date()) else {
            notice = "Choose a future wake window between 1 and 90 minutes."
            return
        }
        if healthConnection == .firstNight {
            let night = Night.firstNight(window: window, earliest: early, latest: late, armedAt: Date(), battery: battery())
            diagnostics.append(night)
            save()
            notice = "First night · alarm at " + late.formatted(date: .omitted, time: .shortened)
            schedule(at: Trial.monitoringStart(earliest: early, latest: late))
            return
        }
        let previous = nights.last
        let reuse = previous?.reason == "Switched off" && previous?.fired == nil && (previous?.latest ?? .distantPast) > Date()
        var history = nights
        if reuse { history.removeLast() }
        let (block, remaining) = Trial.next(history)
        guard let arm = (reuse ? previous?.arm : remaining.randomElement()) else { return }
        let night = Night(block: block, arm: arm, earliest: early, latest: late,
                          allowance: Trial.allowance(history, window: min(Trial.liveMinutes, Int(late.timeIntervalSince(early)/60))),
                          windowID: window.id, armedAt: Date(), batteryStart: battery())
        nights = history + [night]
        save()
        if arm == .benchmark {
            notice = "Set AutoSleep Light Sleep to this window. Turn Arousal off. Log its wake time afterward."
            return
        }
        notice = "Window saved. Keep a Clock alarm at your deadline."
        schedule(at: arm == .fixed ? late.addingTimeInterval(-30) : Trial.monitoringStart(earliest: early, latest: late))
    }
    private func schedule(at date: Date) {
        if let night = current { update(night.id) { $0.decisionLog = WakeDecisionLog(scheduledStart: date) } }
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
        if n.diagnostic?.hasSuffix("-minute test") == true { print("Daytime test runtime started."); fflush(stdout) }
        #endif
        let now = Date()
        if n.decisionLog?.startedAt == nil {
            update(n.id) {
                var log = $0.decisionLog ?? WakeDecisionLog()
                log.startedAt = now
                $0.decisionLog = log
            }
        }
        if n.isOverdueWithoutAlert(at: now) { finish("Missed window"); return }
        if now >= n.latest { tick(); return }
        timer = Timer.scheduledTimer(withTimeInterval: n.latest.timeIntervalSince(now), repeats: false) { [weak self] _ in self?.tick() }
        if let eligible = n.earlyWakeStart, eligible > now {
            eligibilityTimer = Timer.scheduledTimer(withTimeInterval: eligible.timeIntervalSince(now), repeats: false) { [weak self] _ in self?.tick() }
        }
        startHealthSampling(object, for: n)
        if n.arm == .adaptive { tick() }
    }

    private func startHealthSampling(_ object: WKExtendedRuntimeSession, for n: Night) {
        guard !healthDataPaused, pulseQuery == nil else { return }
        let now = Date()
        let pulseStart = now.addingTimeInterval(-5400)
        if n.arm == .adaptive || n.diagnostic == Night.firstNightName || n.diagnostic?.hasSuffix("-minute test") == true {
            let observer = WristObserver()
            wristObserver = observer
            wristNightID = n.id
            wristStart = now
            observer.start(issue: { [weak self, weak observer] issue in
                guard let self, let observer, self.wristObserver === observer else { return }
                self.wristIssue = issue
            }) { [weak self, weak observer] end, coverage, movement, model in
                guard let self, let observer, self.wristObserver === observer,
                      self.current?.id == n.id, !self.healthDataPaused, self.current?.fired == nil,
                      end <= n.latest, Date() <= n.latest else { return }
                let unit = HKUnit.count().unitDivided(by: .minute())
                let history = self.pulseSamples.values.map { ($0.endDate, $0.quantity.doubleValue(for: unit)) }
                let pulse = WristEpoch.pulse(history, ending: end)
                let forest = pulse.isEmpty ? model.motion : model.fusion
                let probabilities = forest.probabilities(movement.merging(pulse) { _, recent in recent })
                guard let winner = probabilities.indices.max(by: { probabilities[$0] < probabilities[$1] }) else { return }
                self.wristReadings.append(WristStageReading(end: end, delivered: Date(), stage: model.stages[winner],
                    score: probabilities[winner], motionCoverage: coverage, pulseAge: pulse["age_s"], modelVersion: model.version))
                if self.wristReadings.count == 10 { self.flushWristReadings() }
            }
        }
        observePulse(object, since: n.diagnostic == nil ? max(n.armedAt ?? pulseStart, pulseStart) : pulseStart)
        if n.arm == .adaptive {
            observeStages(object, since: n.armedAt ?? now)
        }
    }
    private func flushWristReadings() {
        guard let id = wristNightID, !wristReadings.isEmpty else { return }
        let completed = wristReadings
        wristReadings.removeAll(keepingCapacity: true)
        update(id) { $0.wristStageReadings = ($0.wristStageReadings ?? []) + completed }
    }

    private func stopHealthSampling() {
        wristObserver?.stop()
        wristObserver = nil
        flushWristReadings()
        if let id = wristNightID, let start = wristStart {
            let stop = Date()
            let issue = wristIssue
            update(id) { night in
                let complete = max(0, Int(min(stop, night.latest).timeIntervalSince(start)/30))
                night.wristExpectedIntervals = (night.wristExpectedIntervals ?? 0) + complete
                if let issue { night.wristIssue = issue }
            }
        }
        wristStart = nil
        wristIssue = nil
        wristNightID = nil

        if let query = pulseQuery { health.stop(query); pulseQuery = nil }
        pulseSamples.removeAll()
        pulseQueryReturned = false
        if let query = stageQuery { health.stop(query); stageQuery = nil }
        stages.removeAll()
        latestStage = nil
        missingStage = .waiting
    }

    private func stopSampling() {
        stopHealthSampling()
        eligibilityTimer?.invalidate()
        eligibilityTimer = nil
        timer?.invalidate()
        timer = nil
    }
    private func tick() {
        let now = Date()
        guard let object = session, object.state == .running, let n = current, !n.closed, n.fired == nil else { return }
        if n.isOverdueWithoutAlert(at: now) { finish("Missed window"); return }
        let signal = healthDataPaused ? .paused : (latestStage?.signal(at: now) ?? missingStage)
        var log = n.decisionLog ?? WakeDecisionLog()
        log.observe(signal, at: now, for: n)
        guard let why = Trigger.decide(n, at: now, core: signal == .core, healthDataPaused: healthDataPaused) else {
            if log.eligibleChecks != (n.decisionLog?.eligibleChecks ?? 0) || log.coreBeforeEligibility != n.decisionLog?.coreBeforeEligibility {
                update(n.id) { $0.decisionLog = log }
            }
            return
        }
        if why == .core { log.triggerStageEnd = latestStage?.end }
        if why == .deadline { log.pausedAtDeadline = healthDataPaused }
        let requested = Date()
        if n.diagnostic == Night.firstNightName { UserDefaults.standard.removeObject(forKey: firstNightConfirmationKey) }
        object.notifyUser(hapticType: .notification, repeatHandler: nil)
        requestAlarmSound(for: n)
        #if DEBUG
        if n.diagnostic?.hasSuffix("-minute test") == true {
            print("Daytime test requested wrist alert \(requested.timeIntervalSince(n.latest)) seconds from deadline.")
            fflush(stdout)
        }
        #endif
        let unit = HKUnit.count().unitDivided(by: .minute())
        let readings = pulseSamples.values.map { ($0.endDate, $0.quantity.doubleValue(for: unit)) }
        let snapshot = pulseQueryReturned ? PulseSnapshot.measure(readings, at: requested) : nil
        update(n.id) {
            $0.fired = requested; $0.reason = why.rawValue; $0.batteryEnd = battery(); $0.batteryEndAt = requested
            $0.decisionLog = log
            $0.pulseAtAlarm = snapshot
        }
        stopSampling()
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
                    self.missingStage = .failed
                    self.update(n.id) { $0.stageError = error.localizedDescription }
                    self.tick()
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
                self.missingStage = end == nil ? .empty : .ambiguous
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
    @MainActor func timeline(for night: Night) async throws -> [SleepBand] {
        guard let fired = night.fired else { return [] }
        let start = night.armedAt ?? night.earliest.addingTimeInterval(-12 * 3600)
        let end = min(Date(), fired.addingTimeInterval(5 * 60))
        return try await stageTimeline(from: start, to: end)
    }
    @MainActor func sleepHistory(in period: DateInterval, for scale: ResultsPeriod) async throws -> [RecordedSleepDay] {
        let now = Date()
        let calendar = Calendar.current
        let revision = healthRevision
        var result: [RecordedSleepDay] = []
        var start = period.start
        // Limit the lifetime of raw HealthKit samples when browsing a whole year.
        while start < min(period.end, now) {
            try Task.checkCancellation()
            guard !healthDataPaused, revision == healthRevision else { return [] }
            let end = scale == .year ? min(period.end, ResultsPeriod.month.interval(at: start).end) : period.end
            let from = calendar.date(byAdding: .day, value: -1, to: start)!
            let until = min(now, calendar.date(byAdding: .day, value: 1, to: end)!)
            let bands = try await stageTimeline(from: from, to: until)
            result += RecordedSleepDay.mainSleeps(in: bands, wakingIn: DateInterval(start: start, end: end),
                                                  keepBands: scale == .day)
            start = end
        }
        return healthDataPaused || revision != healthRevision ? [] : result
    }
    @MainActor private func stageTimeline(from start: Date, to end: Date) async throws -> [SleepBand] {
        guard !healthDataPaused, start < end else { return [] }
        let revision = healthRevision
        try Task.checkCancellation()
        let range = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKSampleQueryDescriptor(predicates: [.categorySample(type: sleep, predicate: range)], sortDescriptors: [])
        let samples = try await descriptor.result(for: health)
        try Task.checkCancellation()
        guard !healthDataPaused, revision == healthRevision else { return [] }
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
        stopSampling()
        session = nil
        if let n = current {
            update(n.id) { $0.closed = true; if $0.fired == nil { $0.reason = error?.localizedDescription ?? "Session ended before alarm" } }
            notice = error?.localizedDescription ?? ""
        }
    }
}

final class Delegate: NSObject, WKApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching() { UNUserNotificationCenter.current().delegate = self }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.sound]
    }
    func handle(_ extendedRuntimeSession: WKExtendedRuntimeSession) { Alarm.shared.restore(extendedRuntimeSession) }
}
