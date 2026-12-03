import CoreMotion
import Foundation

// One observer per active research window. The serial queue owns its bin buffer.
final class WristObserver {
    private let sensor = CMMotionManager()
    private let queue = OperationQueue()
    private let origin = Date()
    private let uptime = ProcessInfo.processInfo.systemUptime
    private var history = WristHistory()
    private var epoch = 0
    private var buffer = WristEpoch()
    private var reportedIssue = false

    func start(issue: @escaping (String) -> Void,
               receive: @escaping (Date, Double, [String: Double], WatchStageModel) -> Void) {
        guard sensor.isAccelerometerAvailable else {
            issue("Wrist motion unavailable")
            return
        }
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        // Oversample the stored 10 Hz grid so scheduling jitter does not look like a missing bin.
        sensor.accelerometerUpdateInterval = 1.0/25
        sensor.startAccelerometerUpdates(to: queue) { [weak self] sample, error in
            guard let self else { return }
            if let error, !self.reportedIssue {
                self.reportedIssue = true
                DispatchQueue.main.async { issue(error.localizedDescription) }
            }
            guard let sample else { return }
            let elapsed = sample.timestamp - self.uptime
            guard elapsed >= 0 else { return }
            let slot = Int(floor(elapsed*10)), next = slot/300
            guard next >= self.epoch else { return }
            if next > self.epoch {
                if let summary = self.buffer.measurements(), let model = WatchStageModel.bundled {
                    let end = self.origin.addingTimeInterval(Double((self.epoch+1)*30))
                    let values = self.history.append(summary.values, epoch: self.epoch)
                    DispatchQueue.main.async { receive(end, summary.coverage, values, model) }
                }
                self.epoch = next
                self.buffer = WristEpoch()
            }
            let a = sample.acceleration
            self.buffer.add(SIMD3(a.x, a.y, a.z), bin: slot%300)
        }
    }

    func stop() { sensor.stopAccelerometerUpdates() }
    deinit { sensor.stopAccelerometerUpdates() }
}
