import Foundation
import Testing
@testable import TravelArchiveCore

struct PublicCameraCatalogTests {
    private let day = CaptureDay("2026-10-13")!
    private let otherDay = CaptureDay("2026-10-14")!
    private let outsideDay = CaptureDay("2026-10-20")!
    private let zone = TimeZone(identifier: "Asia/Shanghai")!
    private var request: DeviceArchiveRequest {
        DeviceArchiveRequest(name: "公开接口测试", start: day, end: day,
            destination: FileManager.default.temporaryDirectory, timeZoneIdentifier: zone.identifier)
    }
    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private func evidence(_ capture: CaptureDay?, observed: Set<CaptureDay>? = nil, conflict: Bool = false,
                          coordinate: GeoCoordinate? = nil, warnings: [String] = []) -> CameraCaptureEvidence {
        CameraCaptureEvidence(date: DeviceDateResolution(day: capture, basis: "测试日期", warning: nil, hasConflict: conflict),
            observedDays: observed ?? Set([capture].compactMap { $0 }), coordinate: coordinate, warnings: warnings)
    }
    private func file(_ id: String, kind: MediaKind = .photo, related: String? = nil,
                      capture: CaptureDay? = CaptureDay("2026-10-13")!, proof: CameraCaptureEvidence? = nil,
                      name: String? = nil, size: Int64 = 10, sidecars: [PublicCameraSidecar] = []) -> PublicCameraFile {
        PublicCameraFile(id: id, name: name ?? "\(id).\(kind == .video ? "MOV" : "HEIC")", size: size,
            kind: kind, relatedUUID: related, evidence: proof ?? evidence(capture), sidecars: sidecars)
    }
    private func plan(_ files: [PublicCameraFile]) throws -> PublicCameraPlan {
        try PublicCameraCatalog.plan(files: files, request: request, deviceID: "session", deviceName: "测试设备")
    }
    private func metadata(_ value: [AnyHashable: Any]?, catalog: Date? = nil,
                          exif: Date? = nil, gps: String? = nil) throws -> CameraCaptureEvidence {
        try PublicCameraMetadata.resolve(metadata: value, catalogDate: catalog, exifDate: exif, gpsString: gps, timeZone: zone)
    }

    @Test func readsExplicitNestedDateBeforeFilteringCatalogOutsideRange() throws {
        let result = try metadata(["wrapper": ["{Exif}": ["DateTimeOriginal": "2026:10:13 23:59:59"]]],
            catalog: date("2026-10-14T12:00:00+08:00"))
        #expect(result.date.day == day && result.observedDays == [day, otherDay])
        #expect(result.warnings.contains { $0.contains("未按目录日期提前跳过") })
        let output = try plan([file("inside-by-exif", proof: result)])
        #expect(output.report.files.count == 1 && output.report.files[0].captureDay == day)
        #expect(output.report.issues.allSatisfy { $0.scope == .assets(["file:inside-by-exif"]) })
    }

    @Test func catalogInsideButMetadataOutsideRemainsVisibleAndIsNotImported() throws {
        let result = try metadata(["DateTimeOriginal": "2026:10:14 00:01:00"],
            catalog: date("2026-10-13T12:00:00+08:00"))
        let output = try plan([file("outside-by-exif", proof: result)])
        #expect(output.assets.isEmpty && output.report.files.isEmpty && output.report.outsideRangeCount == 1)
        #expect(output.report.issues.contains { $0.scope == .global && $0.message.contains("日期不一致") })
    }

    @Test func conflictingExplicitDatesCannotBeMaskedByCatalogFallback() throws {
        let result = try metadata(["{Exif}": ["DateTimeOriginal": "2026:10:13 10:00:00"],
            "com.apple.quicktime.creationdate": "2026-10-14T10:00:00+08:00"],
            catalog: date("2026-10-13T10:00:00+08:00"))
        #expect(result.date.hasConflict && result.date.day == nil)
        let output = try plan([file("conflict", proof: result)])
        // Conflicted single file is not silently assigned a date and never blocks other files.
        #expect(output.assets.isEmpty && output.report.files.isEmpty)
        #expect(!output.report.issues.contains { $0.isBlocking })
    }

    @Test func publicExifDatePrecedesCatalogAndUnknownDatesAreNotInvented() throws {
        let preferred = try metadata(nil, catalog: date("2026-10-14T01:00:00+08:00"),
            exif: date("2026-10-13T23:00:00+08:00"))
        #expect(preferred.date.day == day && preferred.date.basis.contains("EXIF"))
        let fallback = try metadata(["CreationDate": "2026:10:20 00:00:00", "Model": "iPhone", "DateTimeDigitized": "2026:10:20 00:00:00"],
            catalog: date("2026-10-13T10:00:00+08:00"))
        #expect(fallback.date.day == day && fallback.date.basis.contains("设备报告日期"))
        let absent = try metadata(["Model": "iPhone", "FileModificationDate": "2026:10:13 12:00:00"])
        #expect(absent.date.day == nil)
        let output = try plan([file("unknown-1", proof: absent), file("unknown-2", proof: absent)])
        #expect(output.report.files.isEmpty && output.report.issues.count == 1)
        #expect(output.report.issues[0].message.contains("2 个文件"))
    }

    @Test func unknownDictionaryWrappersPreserveDateEvidence() throws {
        let value: [AnyHashable: Any] = [123: [["DateTimeOriginal": "2026:10:13 10:00:00"]]]
        #expect(try metadata(value).date.day == day)
    }

    @Test func relatedOpaqueValuesPairExactlyWithoutNameHeuristics() throws {
        let output = try plan([file("photo", related: "opaque-related-value", name: "travel.HEIC"),
            file("video", kind: .video, related: "opaque-related-value", name: "completely-different.MOV")])
        #expect(output.assets.count == 1 && output.report.canArchive)
        #expect(Set(output.assets[0].fileIDs) == ["photo", "video"])
        #expect(output.report.files.first { $0.id == "photo" }?.companionIDs == ["video"])
        let independent = try plan([file("photo", name: "IMG_0001.HEIC"), file("video", kind: .video, name: "IMG_0001.MOV")])
        #expect(independent.assets.count == 2 && independent.report.files.allSatisfy { $0.companionIDs.isEmpty })
    }

    @Test func missingOrMismatchedCompanionsBecomeSelectableStandaloneFiles() throws {
        let single = try plan([file("only", related: "one-component",
            sidecars: [PublicCameraSidecar(id: "missing", name: "motion.MOV")])])
        #expect(single.report.canArchive && single.assets.count == 1 && single.assets[0].fileIDs == ["only"])
        #expect(!single.report.issues.contains { $0.isBlocking })
        let selectedSingle = try DevicePlaceSelection.report(
            from: single.report, groups: DevicePlaceSelection.groups(assets: single.assets, resolvedPlaceNames: [:]),
            selectedGroupIDs: [], selectedUnknownAssetIDs: [single.assets[0].id])
        #expect(selectedSingle.canArchive && selectedSingle.files.map(\.id) == ["only"])

        let notEqual = try plan([file("photo", related: "Related", sidecars: [PublicCameraSidecar(id: "video", name: "different-name.MOV")]),
            file("video", kind: .video, related: "related")])
        #expect(notEqual.report.canArchive && notEqual.assets.count == 2 && notEqual.report.files.count == 2)
        #expect(!notEqual.report.issues.contains { $0.isBlocking })
        #expect(notEqual.report.files.allSatisfy { $0.companionIDs.isEmpty })
    }

    @Test func singleRelatedIdentifiersDoNotMisclassifyOrdinaryAssetsAsIncompleteLive() throws {
        // Structural counts from the historical public probe: six HEIC+MOV
        // groups plus two JPG, one MOV, and six PNG singleton related IDs.
        var files: [PublicCameraFile] = []
        for index in 0..<6 {
            files.append(file("p-\(index)", related: "live-\(index)",
                sidecars: [PublicCameraSidecar(id: "v-\(index)", name: "motion-\(index).MOV")]))
            files.append(file("v-\(index)", kind: .video, related: "live-\(index)"))
        }
        for index in 0..<2 { files.append(file("jpg-\(index)", related: "single-jpg-\(index)", name: "ordinary-\(index).JPG")) }
        files.append(file("movie", kind: .video, related: "single-video"))
        for index in 0..<6 { files.append(file("png-\(index)", related: "single-png-\(index)", name: "ordinary-\(index).PNG")) }
        let output = try plan(files)
        #expect(output.report.canArchive && output.report.files.count == 21 && output.assets.count == 15)
        #expect(output.report.files.filter { $0.companionIDs.isEmpty }.count == 9)
        #expect(output.report.files.filter { $0.companionIDs.count == 1 }.count == 12)
        let differentCase = try plan([file("p", related: "Related"), file("v", kind: .video, related: "related")])
        #expect(differentCase.report.canArchive && differentCase.assets.count == 2)
        #expect(differentCase.report.files.allSatisfy { $0.companionIDs.isEmpty })
    }

    @Test func nonMediaAndSameKindSidecarsDoNotAssertLivePhotoRelationships() throws {
        let output = try plan([file("ordinary", related: "single", sidecars: [
            PublicCameraSidecar(id: "edit", name: "edits.AAE"), PublicCameraSidecar(id: "xmp", name: "metadata.XMP"),
            PublicCameraSidecar(id: "raw", name: "original.DNG")])])
        #expect(output.report.canArchive && output.report.files.count == 1 && output.report.issues.isEmpty)
        #expect(output.report.files[0].companionIDs.isEmpty)
        let absentUUID = try plan([file("p", sidecars: [PublicCameraSidecar(id: "v", name: "companion.MOV")]),
            file("v", kind: .video)])
        #expect(absentUUID.report.canArchive && absentUUID.report.files.count == 2)
        #expect(!absentUUID.report.issues.contains { $0.isBlocking })
    }

    @Test func nonStandardGroupsListSelectableStandaloneFilesWithoutBlocking() throws {
        // Real-device case (IMG_E0957 style): edited/original photos and/or extra
        // motion clips share one relatedUUID. Each file must remain selectable.
        for files in [[file("p", related: "group"), file("p2", related: "group")],
                      [file("p", related: "group"), file("v", kind: .video, related: "group"), file("v2", kind: .video, related: "group")]] {
            let output = try plan(files)
            #expect(output.report.canArchive && output.report.files.count == files.count)
            #expect(output.assets.count == files.count && output.assets.allSatisfy { $0.fileIDs.count == 1 })
            #expect(output.report.files.allSatisfy { $0.companionIDs.isEmpty })
            #expect(!output.report.issues.contains { $0.isBlocking })
            let groups = try DevicePlaceSelection.groups(assets: output.assets, resolvedPlaceNames: [:])
            let selected = try DevicePlaceSelection.report(from: output.report, groups: groups, selectedGroupIDs: [], selectedUnknownAssetIDs: Set(output.assets.map(\.id)))
            #expect(selected.canArchive && selected.files.count == files.count)
        }
    }

    @Test func associationSplitStillFiltersEachFileByItsOwnCaptureDay() throws {
        // Different-day companion in one relatedUUID: only the in-range file is
        // offered; out-of-range file is counted outside without blocking import.
        let output = try plan([file("p", related: "group"), file("v", kind: .video, related: "group", capture: otherDay)])
        #expect(output.report.files.map(\.id) == ["p"] && output.assets.count == 1 && output.report.outsideRangeCount == 1)
        #expect(output.report.canArchive)
        let inherited = try plan([file("p", related: "group"), file("v", kind: .video, related: "group", capture: nil)])
        #expect(inherited.report.files.count == 2 && inherited.report.files.allSatisfy { $0.captureDay == day })
        #expect(inherited.report.files.first { $0.id == "v" }?.dateBasis.contains("明确关联") == true)
    }

    @Test func malformedOutOfRangeAssociationDoesNotBlockUnrelatedAsset() throws {
        let malformed = String(repeating: "x", count: 1025)
        let output = try plan([file("good"), file("bad-outside", related: malformed, capture: outsideDay)])
        #expect(output.report.canArchive && output.report.files.map(\.id) == ["good"])
        #expect(output.report.issues.isEmpty)
        let inside = try plan([file("good"), file("bad-inside", related: malformed)])
        #expect(inside.assets.count == 2 && !inside.report.issues.contains { $0.isBlocking })
        let groups = try DevicePlaceSelection.groups(assets: inside.assets, resolvedPlaceNames: [:])
        let selected = try DevicePlaceSelection.report(from: inside.report, groups: groups,
            selectedGroupIDs: [], selectedUnknownAssetIDs: ["file:good"])
        #expect(selected.canArchive && selected.files.map(\.id) == ["good"])
        let selectAll = try DevicePlaceSelection.report(from: inside.report, groups: groups,
            selectedGroupIDs: [], selectedUnknownAssetIDs: Set(inside.assets.map(\.id)))
        #expect(selectAll.canArchive && selectAll.files.count == 2)
    }

    @Test func outsideLibraryWarningsDoNotPolluteSelectedRange() throws {
        let outside = (0..<2590).map { file("outside-\($0)", proof: evidence(outsideDay, warnings: ["范围外回退日期提示"])) }
        let selected = file("inside", proof: evidence(day, warnings: ["范围内回退日期提示"]))
        let output = try plan(outside + [selected])
        #expect(output.report.outsideRangeCount == 2590 && output.report.issues.count == 1)
        #expect(output.report.issues[0].scope == .assets(["file:inside"]))
        let groups = try DevicePlaceSelection.groups(assets: output.assets, resolvedPlaceNames: [:])
        let empty = try DevicePlaceSelection.report(from: output.report, groups: groups, selectedGroupIDs: [], selectedUnknownAssetIDs: [])
        #expect(empty.issues.isEmpty)
    }

    @Test func unsafeNamesSizesAndDuplicateIdentifiersCannotReachArchive() throws {
        for bad in [file("bad", name: "../escape.HEIC"), file("bad", size: 0), file("bad", size: Int64.max)] {
            let output = try plan([bad])
            #expect(output.report.files.isEmpty && !output.report.issues.contains { $0.isBlocking })
        }
        let mixed = try plan([file("bad", size: 0), file("good")])
        #expect(mixed.report.canArchive && mixed.report.files.map(\.id) == ["good"])
        #expect(throws: (any Error).self) { _ = try plan([file("duplicate"), file("duplicate")]) }
        #expect(throws: (any Error).self) { _ = try plan([file("")]) }
    }

    @Test func gpsUsesExplicitReferencesAndQualifiedVideoLocation() throws {
        let southWest = try metadata(["{GPS}": ["Latitude": 31.2, "LatitudeRef": "S", "Longitude": "121.4", "LongitudeRef": "W"]])
        #expect(southWest.coordinate == GeoCoordinate(latitude: -31.2, longitude: -121.4))
        let video = try metadata(["com.apple.quicktime.location.ISO6709": "+31.2000+121.4000+002.0/"])
        #expect(video.coordinate == GeoCoordinate(latitude: 31.2, longitude: 121.4))
        #expect(try metadata(nil, gps: "+00.0000+000.0000/").coordinate == GeoCoordinate(latitude: 0, longitude: 0))
    }

    @Test func invalidOrConflictingGPSBecomesUnknownRatherThanGuessing() throws {
        for value: Any in [true, -31.0, "31 degrees", "NaN"] {
            let result = try metadata(["{GPS}": ["Latitude": value, "LatitudeRef": "N", "Longitude": 121.0, "LongitudeRef": "E"]])
            #expect(result.coordinate == nil)
        }
        for text in ["31.2,121.4", "+91.0000+121.0000/", "+31.0000+181.0000/", "+31.0000+121.0000/\n"] {
            #expect(PublicCameraMetadata.iso6709(text) == nil)
        }
        let conflict = try metadata(["{GPS}": ["Latitude": 31.0, "LatitudeRef": "N", "Longitude": 121.0, "LongitudeRef": "E"]],
            gps: "+32.0000+121.0000/")
        #expect(conflict.coordinate == nil && conflict.warnings.contains { $0.contains("互相不一致") })
        let output = try plan([file("p", related: "live", proof: evidence(day, coordinate: GeoCoordinate(latitude: 31, longitude: 121))),
            file("v", kind: .video, related: "live", proof: evidence(day, coordinate: GeoCoordinate(latitude: 32, longitude: 121)))])
        #expect(output.assets[0].coordinate == nil && output.report.canArchive)
    }

    @Test func excessiveMetadataIsRejectedWithoutTruncatedEvidence() throws {
        let wide = Dictionary(uniqueKeysWithValues: (0..<4001).map { (AnyHashable("field-\($0)"), "value" as Any) })
        #expect(throws: (any Error).self) { _ = try metadata(wide) }
        var nested: [AnyHashable: Any] = ["DateTimeOriginal": "2026:10:13 10:00:00"]
        for _ in 0..<10 { nested = ["wrapper": nested] }
        #expect(throws: (any Error).self) { _ = try metadata(nested) }
    }

    @Test func metadataPrefilterUsesCatalogWindowWithMarginAndWholeRelatedGroup() throws {
        let cands = [
            MetadataCatalogCandidate(id: "inside", relatedUUID: nil, catalogDate: date("2026-10-13T10:00:00+08:00")),
            MetadataCatalogCandidate(id: "margin-before", relatedUUID: nil, catalogDate: date("2026-10-06T12:00:00+08:00")),
            MetadataCatalogCandidate(id: "far-before", relatedUUID: nil, catalogDate: date("2026-10-05T23:59:59+08:00")),
            MetadataCatalogCandidate(id: "far-after", relatedUUID: nil, catalogDate: date("2026-10-22T00:00:00+08:00")),
            MetadataCatalogCandidate(id: "undated", relatedUUID: nil, catalogDate: nil),
            MetadataCatalogCandidate(id: "pair-photo", relatedUUID: "live-A", catalogDate: date("2026-10-13T09:00:00+08:00")),
            MetadataCatalogCandidate(id: "pair-video", relatedUUID: "live-A", catalogDate: date("2026-09-01T09:00:00+08:00")),
            MetadataCatalogCandidate(id: "other-pair-a", relatedUUID: "live-B", catalogDate: date("2020-01-01T00:00:00+08:00")),
            MetadataCatalogCandidate(id: "other-pair-b", relatedUUID: "live-B", catalogDate: date("2020-01-02T00:00:00+08:00"))
        ]
        let ids = try PublicCameraCatalog.metadataInspectionIDs(candidates: cands, request: request)
        #expect(ids == Set(["inside", "margin-before", "undated", "pair-photo", "pair-video"]))
    }

    @Test func prefilteredCompanionInheritsPrimaryDateWithoutConflict() throws {
        let companionProof = CameraCaptureEvidence(
            date: DeviceDateResolution(day: nil, basis: "关联组件随主素材日期", warning: nil),
            observedDays: [], coordinate: nil)
        let photo = PublicCameraFile(id: "photo", name: "IMG_0001.HEIC", size: 100, kind: .photo,
            relatedUUID: "live-1", evidence: evidence(day), sidecars: [PublicCameraSidecar(id: "mov", name: "IMG_0001.MOV")])
        let mov = PublicCameraFile(id: "mov", name: "IMG_0001.MOV", size: 200, kind: .video,
            relatedUUID: "live-1", evidence: companionProof, sidecars: [PublicCameraSidecar(id: "photo", name: "IMG_0001.HEIC")])
        let output = try plan([photo, mov])
        #expect(output.assets.count == 1 && output.report.canArchive && output.report.files.count == 2)
        #expect(output.report.files.first { $0.id == "mov" }?.captureDay == day)
        #expect(output.report.files.first { $0.id == "mov" }?.dateBasis.contains("明确关联") == true)
    }

    @Test func prefilteredFarOutsideFilesDoNotSkewOriginOrSurfaceWarnings() throws {
        let origin = CameraCaptureEvidence(
            date: DeviceDateResolution(day: day, basis: "EXIF", warning: nil), observedDays: [day],
            coordinate: GeoCoordinate(latitude: 31.2, longitude: 121.4), warnings: [],
            origin: CameraOriginEvidence(fingerprint: CameraFingerprint(make: "Apple", model: "iPhone 18 Pro Max", hasCaptureParameters: true), metadataAvailable: true))
        let inside = file("inside", proof: origin)
        let outside = (0..<200).map { i in
            file("old-\(i)", capture: outsideDay, proof: CameraCaptureEvidence(
                date: DeviceDateResolution(day: CaptureDay("2018-06-13")!, basis: "目录日期", warning: "不应出现"), observedDays: [CaptureDay("2018-06-13")!], coordinate: nil,
                warnings: ["范围外回退提示"], origin: .unavailable))
        }
        let output = try plan(outside + [inside])
        #expect(output.report.issues.isEmpty && output.assets.count == 1)
        #expect(output.assets.first?.origin.verdict == .capturedHere)
    }
}
