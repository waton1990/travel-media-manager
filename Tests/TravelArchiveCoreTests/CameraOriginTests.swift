import Foundation
import Testing
@testable import TravelArchiveCore

struct CameraOriginTests {
    private let day = CaptureDay("2026-10-13")!
    private let outsideDay = CaptureDay("2026-10-20")!
    private let zone = TimeZone(identifier: "Asia/Shanghai")!
    private var request: DeviceArchiveRequest {
        DeviceArchiveRequest(name: "来源判定测试", start: day, end: day,
            destination: FileManager.default.temporaryDirectory, timeZoneIdentifier: zone.identifier)
    }
    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private func evidence(_ metadata: [AnyHashable: Any]?, catalog: Date? = nil) throws -> CameraCaptureEvidence {
        try PublicCameraMetadata.resolve(metadata: metadata, catalogDate: catalog, exifDate: nil, gpsString: nil, timeZone: zone)
    }
    private func ownPhotoMetadata(extra: [String: Any] = [:]) -> [AnyHashable: Any] {
        var exif: [String: Any] = ["DateTimeOriginal": "2026:10:13 10:00:00", "LensModel": "iPhone 18 Pro Max back camera"]
        exif.merge(extra) { _, new in new }
        return ["{TIFF}": ["Make": "Apple", "Model": "iPhone 18 Pro Max"], "{Exif}": exif]
    }
    private func otherPhotoMetadata(model: String = "iPhone 15 Pro", date: String = "2026:10:13 10:05:00") -> [AnyHashable: Any] {
        ["{TIFF}": ["Make": "Apple", "Model": model],
         "{Exif}": ["DateTimeOriginal": date]]
    }

    @Test func extractsCameraFingerprintFromExifAndQuickTimeMetadata() throws {
        let photo = try evidence(ownPhotoMetadata())
        #expect(photo.origin.metadataAvailable)
        #expect(photo.origin.fingerprint?.make == "Apple")
        #expect(photo.origin.fingerprint?.model == "iPhone 18 Pro Max")
        #expect(photo.origin.fingerprint?.hasCaptureParameters == true)
        #expect(photo.origin.fingerprint?.displayName == "Apple iPhone 18 Pro Max")

        let video = try evidence(["com.apple.quicktime.make": "Apple",
                                  "com.apple.quicktime.model": "iPhone 18 Pro Max",
                                  "com.apple.quicktime.creationdate": "2026-10-13T10:00:00+08:00"])
        #expect(video.origin.metadataAvailable)
        #expect(video.origin.fingerprint?.model == "iPhone 18 Pro Max")
        #expect(video.origin.fingerprint?.hasCaptureParameters == false)

        let saved = try evidence(["PixelWidth": 1080, "Orientation": 1])
        #expect(saved.origin.metadataAvailable && saved.origin.fingerprint == nil)

        let absent = try evidence(nil)
        #expect(!absent.origin.metadataAvailable && absent.origin.fingerprint == nil)

        let invalid = try evidence(["{TIFF}": ["Make": "Apple", "Model": "   "],
                                    "{Exif}": ["DateTimeOriginal": "2026:10:13 10:00:00"]])
        #expect(invalid.origin.metadataAvailable && invalid.origin.fingerprint == nil)
    }

    @Test func classifierAssignsCapturedReviewAndExcludedVerdicts() {
        let own = CameraOriginEvidence(fingerprint: CameraFingerprint(make: "Apple", model: "iPhone 18 Pro Max", hasCaptureParameters: true), metadataAvailable: true)
        let other = CameraOriginEvidence(fingerprint: CameraFingerprint(make: "Apple", model: "iPhone 15 Pro", hasCaptureParameters: true), metadataAvailable: true)
        let saved = CameraOriginEvidence(fingerprint: nil, metadataAvailable: true)
        let unavailable = CameraOriginEvidence.unavailable
        func photo(_ value: CameraOriginEvidence) -> CameraOriginClassifier.Component { .init(kind: .photo, evidence: value) }
        func video(_ value: CameraOriginEvidence) -> CameraOriginClassifier.Component { .init(kind: .video, evidence: value) }

        let dominant = CameraOriginClassifier.dominantDevice(in: [[photo(own)], [photo(own)], [photo(other)], [video(saved)]])
        #expect(dominant?.model == "iPhone 18 Pro Max")
        #expect(CameraOriginClassifier.assess(components: [photo(own)], dominant: dominant).verdict == .capturedHere)
        let different = CameraOriginClassifier.assess(components: [photo(other)], dominant: dominant)
        #expect(different.verdict == .excluded && different.reason.contains("拍摄设备不同"))
        let noCamera = CameraOriginClassifier.assess(components: [photo(saved)], dominant: dominant)
        #expect(noCamera.verdict == .excluded && noCamera.reason.contains("缺少相机拍摄信息"))
        #expect(CameraOriginClassifier.assess(components: [video(saved)], dominant: dominant).verdict == .needsReview)
        #expect(CameraOriginClassifier.assess(components: [photo(unavailable)], dominant: dominant).verdict == .needsReview)
        // A Live Photo's paired still decides, even if its companion video lacks tags.
        #expect(CameraOriginClassifier.assess(components: [photo(own), video(unavailable)], dominant: dominant).verdict == .capturedHere)
        // Conflicting models inside one associated group stay unresolved.
        #expect(CameraOriginClassifier.assess(components: [photo(own), video(other)], dominant: dominant).verdict == .needsReview)

        let tied = CameraOriginClassifier.dominantDevice(in: [[photo(own)], [photo(other)]])
        #expect(tied == nil)
        #expect(CameraOriginClassifier.assess(components: [photo(own)], dominant: nil).verdict == .needsReview)
        #expect(CameraOriginClassifier.assess(components: [photo(own)], dominant: CameraOriginClassifier.dominantDevice(in: [[photo(own)]])).verdict == .capturedHere)

        let noSignature = CameraOriginClassifier.dominantDevice(in: [[photo(saved)], [video(unavailable)]])
        #expect(noSignature == nil)
        #expect(CameraOriginClassifier.assess(components: [photo(saved)], dominant: nil).verdict == .excluded)
        #expect(CameraOriginClassifier.assess(components: [video(saved)], dominant: nil).verdict == .needsReview)
        #expect(CameraOriginClassifier.assess(components: [photo(unavailable)], dominant: nil).verdict == .needsReview)
    }

    @Test func planAppliesOriginVerdictsOnlyFromInRangePublicMetadata() throws {
        let own = try evidence(ownPhotoMetadata())
        let ownVideo = try evidence(["com.apple.quicktime.make": "Apple",
                                      "com.apple.quicktime.model": "iPhone 18 Pro Max",
                                      "com.apple.quicktime.creationdate": "2026-10-13T10:00:00+08:00"])
        let saved = try evidence(["PixelWidth": 4032, "Orientation": 1], catalog: date("2026-10-13T10:00:00+08:00"))
        let other = try evidence(otherPhotoMetadata(), catalog: date("2026-10-13T10:00:00+08:00"))
        let otherOutside = try evidence(otherPhotoMetadata(model: "Canon EOS R5", date: "2026:10:20 10:05:00"), catalog: date("2026-10-20T10:00:00+08:00"))
        let videoWithoutMetadata = try evidence(nil, catalog: date("2026-10-13T10:00:00+08:00"))

        func file(_ id: String, kind: MediaKind = .photo, related: String? = nil, proof: CameraCaptureEvidence) -> PublicCameraFile {
            PublicCameraFile(id: id, name: "\(id).\(kind == .video ? "MOV" : "HEIC")", size: 10, kind: kind,
                             relatedUUID: related, evidence: proof)
        }
        let output = try PublicCameraCatalog.plan(files: [
            file("own-live", related: "live", proof: own),
            file("own-live-motion", kind: .video, related: "live", proof: ownVideo),
            file("own-photo", proof: own),
            file("saved", proof: saved),
            file("other-device", proof: other),
            file("video-review", kind: .video, proof: videoWithoutMetadata),
            file("outside-canon", proof: otherOutside)
        ], request: request, deviceID: "session", deviceName: "测试设备")

        func origin(_ id: String) -> CameraOriginAssessment? {
            output.assets.first { $0.fileIDs.contains(id) || $0.name.hasPrefix(id) }?.origin
        }
        #expect(origin("own-live")?.verdict == .capturedHere)
        #expect(origin("own-photo")?.verdict == .capturedHere)
        #expect(origin("own-photo")?.reason.contains("iPhone 18 Pro Max") == true)
        #expect(origin("saved")?.verdict == .excluded && origin("saved")?.reason.contains("缺少相机拍摄信息") == true)
        #expect(origin("other-device")?.verdict == .excluded && origin("other-device")?.reason.contains("拍摄设备不同") == true)
        #expect(origin("video-review")?.verdict == .needsReview)
        #expect(output.assets.contains { $0.name.hasPrefix("outside-canon") } == false)
        // Verdicts are advisory only: they never add blocking issues or block archiving.
        #expect(output.report.canArchive)
        #expect(output.report.files.count == 6)

        let selected = try DevicePlaceSelection.report(from: output.report,
            groups: try DevicePlaceSelection.groups(assets: output.assets, resolvedPlaceNames: [:]),
            selectedGroupIDs: [], selectedUnknownAssetIDs: ["related:live", "file:own-photo"])
        #expect(selected.files.count == 3 && selected.canArchive)
    }

    @Test func tiedDevicesKeepFingerprintedAssetsInReview() throws {
        let first = try evidence(ownPhotoMetadata(), catalog: date("2026-10-13T10:00:00+08:00"))
        let second = try evidence(otherPhotoMetadata(), catalog: date("2026-10-13T10:00:00+08:00"))
        func file(_ id: String, proof: CameraCaptureEvidence) -> PublicCameraFile {
            PublicCameraFile(id: id, name: "\(id).HEIC", size: 10, kind: .photo, relatedUUID: nil, evidence: proof)
        }
        let output = try PublicCameraCatalog.plan(files: [file("one", proof: first), file("two", proof: second)],
            request: request, deviceID: "session", deviceName: "测试设备")
        #expect(output.assets.count == 2)
        #expect(output.assets.allSatisfy { $0.origin.verdict == .needsReview && $0.origin.reason.contains("无法确认是否本机") })
    }
}
