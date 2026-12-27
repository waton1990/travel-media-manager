import Foundation

public struct InferredCity: Sendable, Equatable {
    public let name: String
    public let note: String

    public init(name: String, note: String) {
        self.name = name
        self.note = note
    }
}

/// Assigns a best-effort city to assets that have no resolved city name by
/// looking at the nearest located captures before and after them in time.
/// Pure and offline: never calls a geocoder and never rewrites `coordinate`.
public enum CityTimeInference {
    /// When only one side (or two different cities) are nearby, use the closer
    /// neighbour within this window so multi-day travel gaps are not guessed.
    public static let nearestWindowSeconds: TimeInterval = 12 * 3600
    /// When both surrounding located captures belong to the same city, a wider
    /// gap is safe to bridge (e.g. a day of hiking with GPS disabled).
    public static let bracketWindowSeconds: TimeInterval = 36 * 3600

    private struct Neighbor {
        let time: TimeInterval
        let name: String
    }

    public static func infer(assets: [DeviceTravelAsset], resolvedPlaceNames: [String: String]) -> [String: InferredCity] {
        func cleanName(_ raw: String?) -> String? {
            guard let raw else { return nil }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
            return value.isEmpty ? nil : value
        }

        func buildNeighbors(requireCameraOrigin: Bool) -> [Neighbor] {
            assets.compactMap { asset -> Neighbor? in
                guard asset.coordinate != nil, let name = cleanName(resolvedPlaceNames[asset.id]),
                      let date = asset.captureDate, date.timeIntervalSinceReferenceDate.isFinite else { return nil }
                if requireCameraOrigin, asset.origin.verdict == .excluded { return nil }
                return Neighbor(time: date.timeIntervalSinceReferenceDate, name: name)
            }
            .sorted { $0.time < $1.time }
        }

        var neighbors = buildNeighbors(requireCameraOrigin: true)
        if neighbors.isEmpty { neighbors = buildNeighbors(requireCameraOrigin: false) }
        guard !neighbors.isEmpty else { return [:] }

        var result: [String: InferredCity] = [:]
        for asset in assets {
            // Already has a coordinate-based city name -> keep it.
            if asset.coordinate != nil, cleanName(resolvedPlaceNames[asset.id]) != nil { continue }
            guard let date = asset.captureDate, date.timeIntervalSinceReferenceDate.isFinite else { continue }
            let t = date.timeIntervalSinceReferenceDate
            let insertion = upperBound(neighbors, time: t)
            let prev = insertion > 0 ? neighbors[insertion - 1] : nil
            let next = insertion < neighbors.count ? neighbors[insertion] : nil

            if let prev, let next, prev.name == next.name, next.time - prev.time <= bracketWindowSeconds {
                result[asset.id] = InferredCity(
                    name: prev.name,
                    note: "前后有定位素材都在该城市，按拍摄时间归入（\(formatGap(next.time - prev.time))间隔内）")
                continue
            }
            let prevDistance = prev.map { max(0, t - $0.time) } ?? TimeInterval.infinity
            let nextDistance = next.map { max(0, $0.time - t) } ?? TimeInterval.infinity
            if prevDistance <= nextDistance, let prev, prevDistance <= nearestWindowSeconds {
                result[asset.id] = InferredCity(name: prev.name,
                    note: "上一张有定位素材相隔 \(formatGap(prevDistance))，按邻近时间归入")
            } else if let next, nextDistance <= nearestWindowSeconds {
                result[asset.id] = InferredCity(name: next.name,
                    note: "下一张有定位素材相隔 \(formatGap(nextDistance))，按邻近时间归入")
            }
        }
        return result
    }

    /// First index whose neighbor time is strictly greater than `time`.
    private static func upperBound(_ neighbors: [Neighbor], time: TimeInterval) -> Int {
        var low = 0, high = neighbors.count
        while low < high {
            let mid = (low + high) / 2
            if neighbors[mid].time <= time { low = mid + 1 } else { high = mid }
        }
        return low
    }

    private static func formatGap(_ interval: TimeInterval) -> String {
        let minutes = Int((interval / 60).rounded())
        if minutes < 60 { return "\(max(1, minutes)) 分钟" }
        let hours = interval / 3600
        if hours < 10 { return String(format: "%.1f 小时", hours) }
        return "\(Int(hours.rounded())) 小时"
    }
}
