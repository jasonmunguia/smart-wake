import Foundation

struct ParityCase: Decodable {
    let scenario: Int
    let pulse_ages_bpm: [[Double]]
    let values: [String: Double]
    let probabilities: [Double]
}

@main
struct MotionParity {
    static func main() throws {
        let decoder = JSONDecoder()
        let args = CommandLine.arguments
        let model = try decoder.decode(WatchStageModel.self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
        let cases = try decoder.decode([ParityCase].self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
        let end = Date(timeIntervalSince1970: 10000)
        for item in cases {
            var epoch = WristEpoch()
            let k = item.scenario
            for i in 0..<300 where (i+k) % 13 != 0 {
                let j = Double(i)
                epoch.add(SIMD3((0.01+Double(k)*0.012)*sin(j*0.027), 0.038*cos(j*0.05), -0.96+0.001*sin(j*0.6)), bin: i)
            }
            guard let motion = epoch.measurements() else { fatalError("Absent motion estimate") }
            let readings = item.pulse_ages_bpm.map { (end.addingTimeInterval(-$0[0]), $0[1]) }
            let pulse = WristEpoch.pulse(readings, ending: end)
            var history = WristHistory()
            let values = history.append(motion.values, epoch: 0).merging(pulse) { _, recent in recent }
            precondition(Set(values.keys) == Set(item.values.keys), "Feature names differ")
            for (name, expected) in item.values {
                precondition(abs(values[name]! - expected) < 1e-9, "Feature mismatch: \(name)")
            }
            let forest = pulse.isEmpty ? model.motion : model.fusion
            for (actual, expected) in zip(forest.probabilities(values), item.probabilities) {
                precondition(abs(actual-expected) < 1e-9, "Stage probability differs from scikit-learn")
            }
        }
        var past = WristHistory()
        _ = past.append(["step_mean": 0.02], epoch: 0)
        let combined = past.append(["step_mean": 0.04], epoch: 4)
        precondition(combined["window_step_mean_4"] == 0.04 && combined["window_step_mean_20"] == 0.03)
        let restarted = past.append(["step_mean": 0.08], epoch: 24)
        precondition(restarted["window_step_mean_20"] == 0.08)
        precondition(WristEpoch().measurements() == nil)
        print("Passed \(cases.count) Swift/Python wrist-feature and probability comparisons.")
    }
}
