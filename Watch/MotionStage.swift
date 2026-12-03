import Foundation

// Sensor features from one completed 30-second epoch. Each 100 ms bin retains its first sample.
struct WristEpoch {
    private var bins = [SIMD3<Double>?](repeating: nil, count: 300)
    mutating func add(_ acceleration: SIMD3<Double>, bin: Int) {
        guard bins.indices.contains(bin), bins[bin] == nil,
              acceleration.x.isFinite, acceleration.y.isFinite, acceleration.z.isFinite else { return }
        bins[bin] = acceleration
    }

    func measurements() -> (coverage: Double, values: [String: Double])? {
        let samples = bins.compactMap { $0 }
        guard samples.count >= 240 else { return nil }
        func mean(_ values: [SIMD3<Double>]) -> SIMD3<Double> {
            values.reduce(.zero, +) / Double(values.count)
        }
        func length(_ x: SIMD3<Double>) -> Double { sqrt((x*x).sum()) }
        let center = mean(samples)
        let variance = samples.reduce(0.0) { sum, a in
            let d = a - center
            return sum + (d*d).sum()
        } / Double(samples.count)
        let steps = (1..<bins.count).compactMap { i -> Double? in
            guard let a = bins[i-1], let b = bins[i] else { return nil }
            return length(b-a)
        }.sorted()
        let position = Double(steps.count - 1) * 0.9
        let low = Int(position), high = Int(ceil(position))
        let quantile = steps[low] + (steps[high] - steps[low]) * (position - Double(low))
        let shift = mean(bins[150...].compactMap { $0 }) - mean(bins[..<150].compactMap { $0 })
        return (Double(samples.count)/300, [
            "accel_spread": sqrt(variance), "step_mean": steps.reduce(0,+) / Double(steps.count),
            "step_p90": quantile, "moving_fraction": Double(steps.filter { $0 > 0.015 }.count) / Double(steps.count),
            "orientation_change": length(shift)
        ])
    }

    static func pulse(_ readings: [(Date, Double)], ending end: Date) -> [String: Double] {
        var totals = [Double](repeating: 0, count: 180)
        var counts = [Int](repeating: 0, count: 180)
        var latest: (age: Double, bpm: Double)?
        for (date, bpm) in readings {
            let age = end.timeIntervalSince(date)
            guard age > 0, age <= 5400, bpm.isFinite, bpm > 0 else { continue }
            let bin = Int(ceil(age/30)) - 1
            totals[bin] += bpm
            counts[bin] += 1
            if latest == nil || age < latest!.age { latest = (age, bpm) }
        }
        guard let latest, latest.age <= 300 else { return [:] }
        var result = ["age_s": latest.age, "last_bpm": latest.bpm]
        for width in [20, 60, 180] {
            let measured = (0..<width).compactMap { i in counts[i] > 0 ? totals[i] / Double(counts[i]) : nil }
            guard !measured.isEmpty else { continue }
            let average = measured.reduce(0,+) / Double(measured.count)
            result["mean_\(width)"] = average
            if width == 20 {
                result["delta_20"] = latest.bpm - average
                if measured.count > 1 {
                    result["sd_20"] = sqrt(measured.reduce(0) { $0 + pow($1 - average, 2) } / Double(measured.count-1))
                }
            }
        }
        return result
    }
}

struct WatchStageModel: Decodable {
    struct Forest: Decodable {
        let features: [String]
        let base: [Double]
        // Each node stores feature, threshold, left, right, missing-left, is-leaf and leaf weight.
        let trees: [[[Double]]]

        func probabilities(_ values: [String: Double]) -> [Double] {
            let input = features.map { values[$0] ?? .nan }
            var scores = base
            for (i, tree) in trees.enumerated() {
                var index = 0
                while tree[index][5] == 0 {
                    let node = tree[index]
                    let x = input[Int(node[0])]
                    let left = x.isNaN ? node[4] != 0 : x <= node[1]
                    index = Int(left ? node[2] : node[3])
                }
                scores[i % scores.count] += tree[index][6]
            }
            let largest = scores.max()!
            let weights = scores.map { exp($0-largest) }
            let total = weights.reduce(0,+)
            return weights.map { $0/total }
        }
    }

    let version: Int
    let stages: [String]
    let fusion: Forest
    let motion: Forest

    static let bundled: Self? = {
        guard let url = Bundle.main.url(forResource: "watch-stage-v1", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let model = try? JSONDecoder().decode(Self.self, from: data), model.version == 1 else { return nil }
        return model
    }()
}

struct WristHistory {
    private var entries: [(epoch: Int, values: [String: Double])] = []

    mutating func append(_ values: [String: Double], epoch: Int) -> [String: Double] {
        entries.removeAll { $0.epoch <= epoch - 20 }
        entries.append((epoch, values))
        var features = values
        for width in [4, 20] {
            let recent = entries.filter { $0.epoch > epoch - width }
            for name in ["accel_spread", "step_mean", "moving_fraction"] {
                let readings = recent.compactMap { $0.values[name] }
                if !readings.isEmpty {
                    features["window_\(name)_\(width)"] = readings.reduce(0,+) / Double(readings.count)
                }
            }
        }
        return features
    }
}
