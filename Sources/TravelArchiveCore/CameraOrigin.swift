import Foundation

/// Camera identity read from public metadata (ImageIO EXIF/TIFF or QuickTime
/// make/model tags). It is evidence, not an ownership or authorship claim.
public struct CameraFingerprint: Sendable, Equatable {
    public let make: String?
    public let model: String
    public let hasCaptureParameters: Bool

    public init?(make: String?, model: String?, hasCaptureParameters: Bool) {
        let trimmedModel = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedModel.isEmpty, trimmedModel.utf8.count <= 128,
              !trimmedModel.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        let trimmedMake = make?.trimmingCharacters(in: .whitespacesAndNewlines)
        let usableMake = trimmedMake.flatMap { value -> String? in
            guard !value.isEmpty, value.utf8.count <= 128,
                  !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
            return value
        }
        self.make = usableMake
        self.model = trimmedModel
        self.hasCaptureParameters = hasCaptureParameters
    }

    public var displayName: String {
        if let make { return "\(make) \(model)" }
        return model
    }

    var normalizedModel: String {
        model.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .lowercased(with: Locale(identifier: "en_US_POSIX"))
    }
}

/// Why the public metadata does or does not support a camera-origin verdict.
public struct CameraOriginEvidence: Sendable, Equatable {
    public let fingerprint: CameraFingerprint?
    /// The device returned a non-empty metadata dictionary for this file.
    /// `false` means metadata was absent or unavailable, not "no camera tags".
    public let metadataAvailable: Bool

    public init(fingerprint: CameraFingerprint? = nil, metadataAvailable: Bool = false) {
        self.fingerprint = fingerprint
        self.metadataAvailable = metadataAvailable
    }

    public static let unavailable = CameraOriginEvidence()
}

public enum CameraOriginVerdict: String, Sendable, Codable {
    case capturedHere
    case needsReview
    case excluded

    public var label: String {
        switch self {
        case .capturedHere: return "本机拍摄"
        case .needsReview: return "待确认"
        case .excluded: return "已排除"
        }
    }
}

/// A display-only suggestion. It never blocks an explicit user selection.
public struct CameraOriginAssessment: Sendable, Equatable {
    public let verdict: CameraOriginVerdict
    public let reason: String

    public init(verdict: CameraOriginVerdict, reason: String) {
        self.verdict = verdict
        self.reason = reason
    }

    public static let unclassified = CameraOriginAssessment(verdict: .needsReview, reason: "未判断拍摄来源")
}

/// Dominant camera model in the scanned date range, derived only from the
/// catalog's own public EXIF/QuickTime metadata.
public struct CameraOriginDevice: Equatable, Sendable {
    public let model: String
    let normalizedModel: String

    public init?(model: String) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        self.model = trimmed
        self.normalizedModel = trimmed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .lowercased(with: Locale(identifier: "en_US_POSIX"))
    }
}

public enum CameraOriginClassifier {
    public struct Component: Sendable, Equatable {
        public let kind: MediaKind
        public let evidence: CameraOriginEvidence

        public init(kind: MediaKind, evidence: CameraOriginEvidence) {
            self.kind = kind
            self.evidence = evidence
        }
    }

    /// The camera model used by a strict majority of fingerprint-bearing
    /// assets. Ties or a mixed library stay ambiguous instead of guessing.
    public static func dominantDevice(in assets: [[Component]]) -> CameraOriginDevice? {
        var counts: [String: (model: String, count: Int)] = [:]
        for components in assets {
            let models = components.compactMap(\.evidence.fingerprint)
            let keys = Set(models.map(\.normalizedModel))
            guard keys.count == 1, let key = keys.first,
                  let model = models.first(where: { $0.normalizedModel == key })?.model else { continue }
            counts[key, default: (model, 0)].count += 1
        }
        let total = counts.values.reduce(0) { $0 + $1.count }
        guard total > 0, let top = counts.values.max(by: { $0.count < $1.count }),
              top.count * 2 > total else { return nil }
        return CameraOriginDevice(model: top.model)
    }

    public static func assess(components: [Component], dominant: CameraOriginDevice?) -> CameraOriginAssessment {
        let fingerprints = components.compactMap(\.evidence.fingerprint)
        if let fingerprint = fingerprints.first {
            let models = Set(fingerprints.map(\.normalizedModel))
            guard models.count == 1 else {
                return CameraOriginAssessment(verdict: .needsReview,
                                              reason: "关联素材的拍摄设备不一致，请核对")
            }
            guard let dominant else {
                return CameraOriginAssessment(verdict: .needsReview,
                                              reason: "检测到拍摄设备 \(fingerprint.displayName)，无法确认是否本机")
            }
            if fingerprint.normalizedModel == dominant.normalizedModel {
                return CameraOriginAssessment(verdict: .capturedHere,
                                              reason: "本机相机拍摄（\(fingerprint.displayName)）")
            }
            return CameraOriginAssessment(verdict: .excluded,
                                          reason: "拍摄设备不同（\(fingerprint.displayName)）")
        }
        if components.contains(where: { $0.kind == .photo && $0.evidence.metadataAvailable }) {
            return CameraOriginAssessment(verdict: .excluded,
                                          reason: "缺少相机拍摄信息（可能是保存、下载或截屏）")
        }
        if components.contains(where: { $0.evidence.metadataAvailable }) {
            return CameraOriginAssessment(verdict: .needsReview,
                                          reason: "视频缺少可确认的拍摄设备信息")
        }
        return CameraOriginAssessment(verdict: .needsReview,
                                      reason: "未读取到可用拍摄信息，无法判断来源")
    }
}
