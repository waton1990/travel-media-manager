import Foundation
import Testing
@testable import TravelArchiveCore

@Suite struct CityTimeInferenceTests {
    private func asset(_ id: String, hours: Double, lat: Double? = 35.0, cityKind: CameraOriginVerdict = .capturedHere) -> DeviceTravelAsset {
        let coord = lat.map { GeoCoordinate(latitude: $0, longitude: 135.5)! }
        let origin = CameraOriginAssessment(verdict: cityKind, reason: "测试")
        return DeviceTravelAsset(id: id, name: "\(id).HEIC", kind: .photo,
            captureDay: CaptureDay("2026-12-20")!, coordinate: coord, fileIDs: [id],
            origin: origin, captureDate: Date(timeIntervalSince1970: hours * 3600))
    }

    @Test func unlocatedBetweenSameCityUsesThatCityAcrossWideGap() throws {
        let base = 1_700_000_000.0 / 3600
        let assets = [
            asset("a", hours: base, lat: 34.7),
            asset("gap1", hours: base + 5, lat: nil),
            asset("gap2", hours: base + 20, lat: nil),
            asset("b", hours: base + 28, lat: 34.71),
        ]
        let names = ["a": "日本 · Osaka · 大坂", "b": "日本 · Osaka · 大坂"]
        let inferred = CityTimeInference.infer(assets: assets, resolvedPlaceNames: names)
        #expect(inferred["gap1"]?.name == "日本 · Osaka · 大坂")
        #expect(inferred["gap2"]?.name == "日本 · Osaka · 大坂")
        #expect(inferred["a"] == nil)
    }

    @Test func unlocatedBetweenDifferentCitiesUsesNearerSideWithinTwelveHours() throws {
        let base = 1_700_000_000.0 / 3600
        let assets = [
            asset("left", hours: base, lat: 35.0),
            asset("nearLeft", hours: base + 2, lat: nil),     // 2h from left, 8h from right
            asset("midpointTie", hours: base + 5, lat: nil),  // tie -> previous
            asset("nearRight", hours: base + 8, lat: nil),    // 8h from left, 2h from right
            asset("right", hours: base + 10, lat: 34.7),
        ]
        let names = ["left": "城市A", "right": "城市B"]
        let inferred = CityTimeInference.infer(assets: assets, resolvedPlaceNames: names)
        #expect(inferred["nearLeft"]?.name == "城市A")
        #expect(inferred["midpointTie"]?.name == "城市A")
        #expect(inferred["nearRight"]?.name == "城市B")
    }

    @Test func distantGapOverTwelveHoursStaysUnknown() throws {
        let base = 1_700_000_000.0 / 3600
        let assets = [
            asset("a", hours: base, lat: 35.0),
            asset("isolated", hours: base + 48, lat: nil),
            asset("b", hours: base + 96, lat: 34.0),
        ]
        let names = ["a": "城市A", "b": "城市B"]
        let inferred = CityTimeInference.infer(assets: assets, resolvedPlaceNames: names)
        #expect(inferred["isolated"] == nil)
        #expect(CityTimeInference.infer(assets: assets, resolvedPlaceNames: ["a": "城市A"]).count <= 1)
    }

    @Test func excludedDownloadedPhotosDoNotPullCityAssignment() throws {
        let base = 1_700_000_000.0 / 3600
        let assets = [
            asset("real", hours: base, lat: 35.0),
            asset("meme", hours: base + 0.1, lat: 31.2, cityKind: .excluded),
            asset("nogps", hours: base + 0.5, lat: nil),
        ]
        let names = ["real": "真城市", "meme": "下载图城市"]
        let inferred = CityTimeInference.infer(assets: assets, resolvedPlaceNames: names)
        #expect(inferred["nogps"]?.name == "真城市")
    }

    @Test func groupsPlaceInferredAssetsIntoCityAndReportAcceptsThem() throws {
        let dir = FileManager.default.temporaryDirectory
        let req = DeviceArchiveRequest(name: "推断测试", start: CaptureDay("2026-12-20")!, end: CaptureDay("2026-12-20")!,
                                       destination: dir, timeZoneIdentifier: "Asia/Shanghai")
        let photoFile = DeviceMediaItem(id: "nogps", name: "IMG_1.HEIC", kind: .photo, size: 100, captureDay: req.start, dateBasis: "测试")
        let report = DeviceScanReport(request: req, deviceID: "dev", deviceName: "iPhone",
                                      files: [photoFile], issues: [], outsideRangeCount: 0, ignoredCount: 0)
        let assetNoGPS = DeviceTravelAsset(id: "nogps-asset", name: "IMG_1.HEIC", kind: .photo, captureDay: req.start,
                                          coordinate: nil, fileIDs: ["nogps"],
                                          origin: CameraOriginAssessment(verdict: .capturedHere, reason: "测试"),
                                          captureDate: Date(timeIntervalSince1970: 1_700_000_000))
        let groups = try DevicePlaceSelection.groups(assets: [assetNoGPS], resolvedPlaceNames: [:],
                                                     inferredPlaces: ["nogps-asset": InferredCity(name: "日本 · 大阪", note: "测试推断")])
        #expect(groups.count == 1 && !groups[0].isUnknown && groups[0].assets[0].placeIsInferred)
        let selected = try DevicePlaceSelection.report(from: report, groups: groups,
                                                       selectedGroupIDs: [groups[0].id], selectedUnknownAssetIDs: [])
        #expect(selected.canArchive && selected.files.map(\.id) == ["nogps"])
    }

    @Test func duplicateLivePhotoPairsKeepSharedSuffixStem() throws {
        let dir = FileManager.default.temporaryDirectory
        let day = CaptureDay("2026-12-20")!
        let req = DeviceArchiveRequest(name: "同名实况", start: day, end: day, destination: dir, timeZoneIdentifier: "Asia/Shanghai")
        let items = [
            DeviceMediaItem(id: "p1", name: "IMG_5.HEIC", kind: .photo, size: 100, captureDay: day, dateBasis: "测试", companionIDs: ["v1"]),
            DeviceMediaItem(id: "v1", name: "IMG_5.MOV", kind: .video, size: 200, captureDay: day, dateBasis: "测试", companionIDs: ["p1"]),
            DeviceMediaItem(id: "p2", name: "img_5.heic", kind: .photo, size: 110, captureDay: day, dateBasis: "测试", companionIDs: ["v2"]),
            DeviceMediaItem(id: "v2", name: "IMG_5.MOV", kind: .video, size: 210, captureDay: day, dateBasis: "测试", companionIDs: ["p2"]),
        ]
        let original = try DeviceMediaPlanner.scan(items: items, request: req, deviceID: "dev", deviceName: "iPhone")
        #expect(!original.canArchive)
        let assets = [
            DeviceTravelAsset(id: "a1", name: "IMG_5.HEIC", kind: .photo, captureDay: day, coordinate: GeoCoordinate(latitude: 34.69, longitude: 135.5), fileIDs: ["p1", "v1"]),
            DeviceTravelAsset(id: "a2", name: "img_5.heic", kind: .photo, captureDay: day, coordinate: GeoCoordinate(latitude: 34.68, longitude: 135.5), fileIDs: ["p2", "v2"]),
        ]
        let groups = [DevicePlaceGroup(id: "place:Osaka", name: "日本 · Osaka", assets: assets)]
        let planned = try DevicePlaceSelection.report(from: original, groups: groups, selectedGroupIDs: ["place:Osaka"], selectedUnknownAssetIDs: [])
        #expect(planned.canArchive && planned.files.count == 4)
        #expect(Set(planned.files.map { $0.name.lowercased() }).count == 4)
        let pair1 = planned.files.filter { $0.id == "p1" || $0.id == "v1" }.map { ($0.name as NSString).deletingPathExtension.lowercased() }
        let pair2 = planned.files.filter { $0.id == "p2" || $0.id == "v2" }.map { ($0.name as NSString).deletingPathExtension.lowercased() }
        #expect(pair1.count == 2 && pair1[0] == pair1[1])
        #expect(pair2.count == 2 && pair2[0] == pair2[1])
        #expect(pair1[0] != pair2[0])
    }
}
