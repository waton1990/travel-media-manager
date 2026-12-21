import AVFoundation
import CoreFoundation
import Foundation
import ImageIO

/// Values from public camera metadata only. This type makes no ownership or
/// “Taken by Me” assertion. All supplied files are assessed before date filtering.
public struct CameraCaptureEvidence: Sendable {
    public let date: DeviceDateResolution
    public let observedDays: Set<CaptureDay>
    public let coordinate: GeoCoordinate?
    public let warnings: [String]
    /// Public camera-identity evidence only; never used to assert authorship.
    public let origin: CameraOriginEvidence

    public init(date: DeviceDateResolution, observedDays: Set<CaptureDay>, coordinate: GeoCoordinate?, warnings: [String] = [],
                origin: CameraOriginEvidence = .unavailable) {
        self.date = date; self.observedDays = observedDays; self.coordinate = coordinate; self.warnings = warnings
        self.origin = origin
    }
}

public enum PublicCameraMetadata {
    private static let cameraParameterKeys: Set<String> = [
        "LensModel", "FNumber", "ExposureTime", "FocalLength", "FocalLenIn35mmFilm",
        "FocalLengthIn35mmFilm", "ISOSpeedRatings", "ApertureValue", "ShutterSpeedValue"
    ]

    private static func cameraText(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 128,
              !trimmed.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return trimmed
    }

    /// ImageCaptureCore dictionaries can have wrappers. Only explicit ImageIO
    /// capture/GPS fields and qualified QuickTime fields are interpreted.
    public static func resolve(metadata: [AnyHashable: Any]?, catalogDate: Date?, exifDate: Date?,
                               gpsString: String?, timeZone: TimeZone) throws -> CameraCaptureEvidence {
        var dates: [DeviceDateResolution] = []
        var coordinates: [GeoCoordinate] = []
        var warnings: [String] = []
        var visited = 0
        var sawMetadataKey = false
        var cameraMake: String?
        var cameraModel: String?
        var hasCaptureParameters = false
        let quickDateKeys = Set([AVMetadataKey.quickTimeMetadataKeyCreationDate.rawValue,
                                AVMetadataIdentifier.quickTimeMetadataCreationDate.rawValue])
        func walk(_ value: Any, depth: Int) throws {
            visited += 1
            guard depth <= 8, visited <= 4000 else {
                throw ArchiveError.invalid("设备返回的元数据结构过大，已停止扫描；不会使用截断的日期或位置结果。")
            }
            if let dictionary = value as? NSDictionary {
                for (rawKey, child) in dictionary {
                    visited += 1
                    guard visited <= 4000 else { throw ArchiveError.invalid("设备元数据字段过多，已停止扫描。") }
                    if let key = rawKey as? String {
                        sawMetadataKey = true
                        if key == (kCGImagePropertyExifDateTimeOriginal as String) || quickDateKeys.contains(key) {
                            dates.append(DeviceCaptureDateResolver.resolve(metadata: [key: child], deviceDate: nil, timeZone: timeZone))
                        } else if key == (kCGImagePropertyGPSDictionary as String), let gps = child as? NSDictionary {
                            if let coordinate = exifCoordinate(gps) { coordinates.append(coordinate) }
                            else { warnings.append("公开 GPS 元数据不完整或无效，未据此推断城市。") }
                        } else if key == "com.apple.quicktime.location.ISO6709", let value = child as? String {
                            if let coordinate = iso6709(value) { coordinates.append(coordinate) }
                            else { warnings.append("视频的公开位置格式无法识别，未据此推断城市。") }
                        } else if key == "Make" || key == "com.apple.quicktime.make" {
                            if cameraMake == nil { cameraMake = cameraText(child) }
                        } else if key == "Model" || key == "com.apple.quicktime.model" {
                            if cameraModel == nil { cameraModel = cameraText(child) }
                        } else if cameraParameterKeys.contains(key), !(child is NSNull) {
                            hasCaptureParameters = true
                        }
                    }
                    if child is NSDictionary || child is NSArray { try walk(child, depth: depth + 1) }
                }
            } else if let array = value as? NSArray {
                for child in array { try walk(child, depth: depth + 1) }
            }
        }
        if let metadata { try walk(metadata as NSDictionary, depth: 0) }
        if let gpsString, !gpsString.isEmpty {
            if let coordinate = iso6709(gpsString) { coordinates.append(coordinate) }
            else { warnings.append("设备公开位置字符串无法识别，未据此推断城市。") }
        }
        let catalog = DeviceCaptureDateResolver.resolve(metadata: nil, deviceDate: catalogDate, timeZone: timeZone)
        let exif = DeviceCaptureDateResolver.resolve(metadata: nil, deviceDate: exifDate, timeZone: timeZone)
        let reliableDays = Set(dates.compactMap(\.day))
        var observedDays = reliableDays
        if let day = catalog.day { observedDays.insert(day) }
        if let day = exif.day { observedDays.insert(day) }
        warnings.append(contentsOf: dates.compactMap(\.warning))
        let result: DeviceDateResolution
        if reliableDays.count > 1 || dates.contains(where: \.hasConflict) {
            result = DeviceDateResolution(day: nil, basis: "公开拍摄元数据冲突",
                warning: "公开拍摄元数据包含不同日期，该素材及关联组件需要重新核对。", hasConflict: true)
        } else if let preferred = dates.first(where: { $0.day != nil }) {
            result = preferred
        } else if let day = exif.day {
            result = DeviceDateResolution(day: day, basis: "设备公开 EXIF 日期（旅行时区：\(timeZone.identifier)）",
                warning: "没有可解析的原始日期字段，按设备公开 EXIF 日期匹配。")
        } else { result = catalog }
        if observedDays.count > 1 {
            let selected = result.day.map { "采用\(result.basis)：\($0)" } ?? "无法自动确定旅行日期"
            warnings.append("公开拍摄元数据与目录日期不一致（\(observedDays.sorted().map(\.description).joined(separator: "、"))）；\(selected)。已检查元数据，未按目录日期提前跳过。")
        }
        if let warning = result.warning { warnings.append(warning) }
        let uniqueCoordinates = Set(coordinates)
        if uniqueCoordinates.count > 1 { warnings.append("公开位置字段互相不一致，该素材放入“位置未知”。") }
        var seen = Set<String>()
        let originEvidence = CameraOriginEvidence(
            fingerprint: CameraFingerprint(make: cameraMake, model: cameraModel, hasCaptureParameters: hasCaptureParameters),
            metadataAvailable: sawMetadataKey)
        return CameraCaptureEvidence(date: result, observedDays: observedDays,
            coordinate: uniqueCoordinates.count == 1 ? uniqueCoordinates.first : nil,
            warnings: warnings.filter { seen.insert($0).inserted },
            origin: originEvidence)
    }

    private static func decimal(_ value: Any?) -> Double? {
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            return number.doubleValue.isFinite ? number.doubleValue : nil
        }
        guard let text = value as? String, text.utf8.count <= 32,
              text.range(of: #"^[+-]?[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil,
              !text.contains("\n"), !text.contains("\r"), let value = Double(text), value.isFinite else { return nil }
        return value
    }

    private static func exifCoordinate(_ gps: NSDictionary) -> GeoCoordinate? {
        guard let latitude = decimal(gps[kCGImagePropertyGPSLatitude as String]),
              let longitude = decimal(gps[kCGImagePropertyGPSLongitude as String]),
              let latitudeRef = gps[kCGImagePropertyGPSLatitudeRef as String] as? String,
              let longitudeRef = gps[kCGImagePropertyGPSLongitudeRef as String] as? String,
              ["N", "S"].contains(latitudeRef), ["E", "W"].contains(longitudeRef),
              latitude >= 0, longitude >= 0 else { return nil }
        return GeoCoordinate(latitude: latitudeRef == "S" ? -latitude : latitude,
                             longitude: longitudeRef == "W" ? -longitude : longitude)
    }

    /// Accept only signed decimal-degree ISO 6709, including optional altitude.
    public static func iso6709(_ value: String) -> GeoCoordinate? {
        guard value.utf8.count <= 128,
              let expression = try? NSRegularExpression(pattern: #"^([+-][0-9]{2}(?:\.[0-9]+)?)([+-][0-9]{3}(?:\.[0-9]+)?)(?:[+-][0-9]+(?:\.[0-9]+)?)?/$"#),
              let match = expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              match.range.length == value.utf16.count,
              let latitudeRange = Range(match.range(at: 1), in: value),
              let longitudeRange = Range(match.range(at: 2), in: value),
              let latitude = Double(value[latitudeRange]), let longitude = Double(value[longitudeRange]) else { return nil }
        return GeoCoordinate(latitude: latitude, longitude: longitude)
    }
}

/// A direct public ICCameraFile.sidecarFiles reference, never a filename match.
public struct PublicCameraSidecar: Sendable {
    public let id: String
    public let name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

public struct PublicCameraFile: Sendable {
    public let id: String
    public let name: String
    public let size: Int64
    public let kind: MediaKind
    public let relatedUUID: String?
    public let sidecars: [PublicCameraSidecar]
    public let evidence: CameraCaptureEvidence
    public init(id: String, name: String, size: Int64, kind: MediaKind, relatedUUID: String?, evidence: CameraCaptureEvidence,
                sidecars: [PublicCameraSidecar] = []) {
        self.id = id; self.name = name; self.size = size; self.kind = kind
        self.relatedUUID = relatedUUID; self.evidence = evidence
        self.sidecars = sidecars
    }
}

public struct PublicCameraPlan: Sendable {
    public let report: DeviceScanReport
    public let assets: [DeviceTravelAsset]
}

public enum PublicCameraCatalog {
    public static func kind(filename: String) -> MediaKind? {
        let kind = DeviceMediaPlanner.extensions[(filename as NSString).pathExtension.lowercased()]
        return kind == .photo || kind == .video ? kind : nil
    }

    /// Relationships are exact public relatedUUID equality across the whole
    /// catalog. Names, camera make/model, groupUUID and RAW links never pair Live
    /// Photos or determine who captured an asset. Downloaded pairs still have
    /// to pass LivePhotoPairVerifier before either component is committed.
    /// A singleton relatedUUID is also present on ordinary JPG/PNG/video assets;
    /// only a direct still/video sidecar reference establishes a required mate.
    public static func plan(files: [PublicCameraFile], request: DeviceArchiveRequest,
                            deviceID: String, deviceName: String) throws -> PublicCameraPlan {
        try request.validateBasics()
        guard Set(files.map(\.id)).count == files.count, files.allSatisfy({ !$0.id.isEmpty }) else {
            throw ArchiveError.invalid("公开设备目录存在重复或缺失标识，请重新扫描。")
        }
        var groups: [String: [PublicCameraFile]] = [:]
        var invalidRelationships = Set<String>()
        var requiredLinks: [String: Set<String>] = [:]
        for file in files {
            for sidecar in file.sidecars {
                let sidecarKind = kind(filename: sidecar.name)
                guard (file.kind == .photo && sidecarKind == .video) ||
                      (file.kind == .video && sidecarKind == .photo) else { continue }
                // AAE/XMP and RAW+JPG references are not Live Photo evidence.
                requiredLinks[file.id, default: []].insert(sidecar.id)
                requiredLinks[sidecar.id, default: []].insert(file.id)
            }
            if let related = file.relatedUUID, !related.isEmpty {
                // Apple's contract is equality, not a UUID parser or case fold.
                // Bound malformed input without preventing unrelated imports.
                if related.utf8.count > 1024 || related.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                    let id = "invalid:\(file.id)"
                    groups[id] = [file]; invalidRelationships.insert(id)
                } else { groups["related:\(related)", default: []].append(file) }
            } else { groups["file:\(file.id)", default: []].append(file) }
        }
        var items: [DeviceMediaItem] = []
        var assets: [DeviceTravelAsset] = []
        var issues: [DeviceScanIssue] = []
        var outside = 0
        var undated = 0
        // Camera-origin verdicts use only public metadata from the assets in
        // the requested date range. Out-of-range files cannot skew the result.
        var originComponents: [(id: String, components: [CameraOriginClassifier.Component])] = []
        for groupID in groups.keys.sorted() {
            let group = groups[groupID]!.sorted { $0.id < $1.id }
            let observedDays = group.reduce(into: Set<CaptureDay>()) { $0.formUnion($1.evidence.observedDays) }
            guard observedDays.contains(where: { request.start <= $0 && $0 <= request.end }) else { continue }
            let components = group.map {
                CameraOriginClassifier.Component(kind: $0.kind, evidence: $0.evidence.origin)
            }
            originComponents.append((groupID, components))
        }
        let dominantDevice = CameraOriginClassifier.dominantDevice(in: originComponents.map(\.components))
        let originByGroup = Dictionary(uniqueKeysWithValues: originComponents.map { entry in
            (entry.id, CameraOriginClassifier.assess(components: entry.components, dominant: dominantDevice))
        })
        for groupID in groups.keys.sorted() {
            let group = groups[groupID]!.sorted { $0.id < $1.id }
            let chosenDays = Set(group.compactMap { $0.evidence.date.day })
            let observedDays = group.reduce(into: chosenDays) { $0.formUnion($1.evidence.observedDays) }
            let matchingDay = observedDays.sorted().first { request.start <= $0 && $0 <= request.end }
            let primary = group.first(where: { $0.kind == .photo }) ?? group[0]
            let groupIDs = Set(group.map(\.id))
            var problem: String?
            if invalidRelationships.contains(groupID) {
                problem = "公开关联标识无效，未按名称猜测实况配对，暂不能归档该素材。"
            } else if group.contains(where: { $0.evidence.date.hasConflict }) || chosenDays.count > 1 {
                problem = "明确关联素材的拍摄日期有冲突，未自动拆分或导入；请核对日期后重新扫描。"
            } else if group.contains(where: { !(requiredLinks[$0.id] ?? []).isSubset(of: groupIDs.subtracting([$0.id])) }) {
                problem = "公开目录明确列出的照片或视频伴随组件缺失，或关联标识不一致，未拆分导入。"
            } else if group.count > 1 && !(group.count == 2 && group.filter({ $0.kind == .photo }).count == 1 && group.filter({ $0.kind == .video }).count == 1) {
                problem = "公开关联标识没有对应一张照片和一段视频的完整组合，未将缺失或多余组件降级为独立素材。"
            } else if group.contains(where: { !DeviceMediaPlanner.hasSafeName($0.name) || $0.size <= 0 || $0.size > Int64.max / 2 }) {
                problem = "公开目录中的文件名或大小无效，暂不能安全归档。"
            }
            guard let matchingDay else {
                if observedDays.isEmpty { undated += group.count }
                else { outside += group.count }
                continue
            }
            // Keep warnings for groups whose chosen or observed dates intersect
            // the request. An EXIF-outside/catalog-inside conflict remains visible
            // globally because no selectable asset can own that warning.
            let isSelectedDay = chosenDays.first.map { request.start <= $0 && $0 <= request.end } ?? false
            let scope: DeviceScanIssue.Scope = problem != nil || isSelectedDay ? .assets([groupID]) : .global
            for file in group {
                for (index, warning) in file.evidence.warnings.enumerated() {
                    issues.append(DeviceScanIssue(id: "metadata:\(file.id):\(index)", name: file.name, message: warning, scope: scope))
                }
            }
            if let problem {
                assets.append(DeviceTravelAsset(id: groupID, name: primary.name, kind: primary.kind,
                    captureDay: matchingDay, coordinate: nil, fileIDs: [],
                    origin: originByGroup[groupID] ?? .unclassified))
                issues.append(DeviceScanIssue(id: "blocked:\(groupID)", name: primary.name, message: problem,
                    isBlocking: true, scope: .assets([groupID])))
                continue
            }
            guard let day = chosenDays.first else {
                undated += group.count
                continue
            }
            guard request.start <= day, day <= request.end else { outside += group.count; continue }
            let fileIDs = group.map(\.id)
            for file in group {
                items.append(DeviceMediaItem(id: file.id, name: file.name, kind: file.kind, size: file.size,
                    captureDay: day, dateBasis: file.evidence.date.day == nil ? "明确关联组件的拍摄日期（\(day)）" : file.evidence.date.basis,
                    companionIDs: fileIDs.filter { $0 != file.id }))
            }
            let coordinates = Set(group.compactMap { $0.evidence.coordinate })
            if coordinates.count > 1 {
                issues.append(DeviceScanIssue(id: "location:\(groupID)", name: primary.name,
                    message: "关联组件的位置不一致，整组放入“位置未知”。", scope: .assets([groupID])))
            }
            assets.append(DeviceTravelAsset(id: groupID, name: primary.name, kind: primary.kind, captureDay: day,
                coordinate: coordinates.count == 1 ? coordinates.first : nil, fileIDs: fileIDs,
                origin: originByGroup[groupID] ?? .unclassified))
        }
        if undated > 0 {
            issues.append(DeviceScanIssue(id: "metadata:undated", name: "日期未知",
                message: "全库有 \(undated) 个文件未取得可用拍摄日期，无法判断是否属于本次旅行，未纳入；不会使用文件修改时间或文件名推断。"))
        }
        let checked = try DeviceMediaPlanner.scan(items: items, request: request, deviceID: deviceID, deviceName: deviceName)
        guard checked.files.count == items.count else { throw ArchiveError.invalid("公开目录无法生成完整归档计划，请重新扫描。") }
        let report = DeviceScanReport(request: request, deviceID: deviceID, deviceName: deviceName,
            files: checked.files, issues: issues + checked.issues, outsideRangeCount: outside, ignoredCount: checked.ignoredCount)
        return PublicCameraPlan(report: report, assets: assets)
    }
}
