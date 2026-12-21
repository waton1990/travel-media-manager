import Foundation
import Testing
@testable import TravelArchiveCore

struct MediaFormatsAndOfflineTests {
    private let day = CaptureDay("2026-08-26")!

    @Test func rawAndActionCameraExtensionsShareOneAllowlist() {
        for name in ["IMG.CR2", "IMG.CR3", "DSC.NEF", "DSC.ARW", "DSC.RAF", "P100.RW2",
                     "P100.ORF", "P100.PEF", "IMG_0001.DNG", "IMG.X3F", "IMG.WEBP", "IMG.AVIF"] {
            #expect(MediaFormats.kind(forFilename: name) == .photo, "\(name)")
        }
        for name in ["clip.MP4", "clip.MOV", "00001.MTS", "00001.M2TS", "VID.INSV",
                     "clip.MXF", "clip.AVI", "clip.3GP", "clip.WEBM", "clip.MKV"] {
            #expect(MediaFormats.kind(forFilename: name) == .video, "\(name)")
        }
        for name in ["clip.LRF", "clip.LRV", "clip.THM", "IMG.AAE", "sidecar.XMP", "notes.txt"] {
            #expect(MediaFormats.kind(forFilename: name) == nil, "\(name)")
        }
        #expect(MediaScanner.supportedExtensions.isSuperset(of: ["cr2", "cr3", "nef", "arw", "dng", "mts", "insv", "x3f"]))
    }

    @Test func folderArchiveAcceptsAFakeRawFileWithoutTranscoding() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RawArchiveTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        let destination = root.appendingPathComponent("destination", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let rawURL = source.appendingPathComponent("IMG_1234.ARW")
        let bytes = Data((0..<4096).map { UInt8($0 & 0xFF) })
        try bytes.write(to: rawURL)
        let request = ArchiveRequest(name: "RAW 旅行", start: day, end: day, source: source, destination: destination)
        let file = MediaFile(url: rawURL, kind: .photo, captureDay: day, dateBasis: "EXIF fixture", snapshot: try FileSnapshot.read(rawURL))
        let report = ScanReport(request: request, files: [file], issues: [], outsideRangeCount: 0, ignoredCount: 0)
        let result = try await ArchiveEngine.archive(report: report)
        #expect(result.fileCount == 1)
        #expect(try Data(contentsOf: result.targetURL.appendingPathComponent("IMG_1234.ARW")) == bytes)
    }

    @Test func offlineCityIndexMatchesKnownPlacesLocally() throws {
        #expect(OfflineCityIndex.isAvailable)
        #expect(OfflineCityIndex.cityCount > 230_000)
        let beijing = try #require(OfflineCityIndex.lookup(GeoCoordinate(latitude: 39.9042, longitude: 116.4074)!))
        #expect(beijing == "中国 · 北京市 · 北京")
        let shanghai = try #require(OfflineCityIndex.lookup(GeoCoordinate(latitude: 31.2304, longitude: 121.4737)!))
        #expect(shanghai.contains("中国") && shanghai.contains("上海"))
        let taiyuan = try #require(OfflineCityIndex.lookup(GeoCoordinate(latitude: 37.87, longitude: 112.55)!))
        #expect(taiyuan.contains("山西省") && taiyuan.contains("太原"))
        let tokyo = try #require(OfflineCityIndex.lookup(GeoCoordinate(latitude: 35.68, longitude: 139.76)!))
        #expect(tokyo.contains("日本") && tokyo.contains("东京"))
        let paris = try #require(OfflineCityIndex.lookup(GeoCoordinate(latitude: 48.8566, longitude: 2.3522)!))
        #expect(paris.contains("法国") && paris.contains("巴黎"))
        let newYork = try #require(OfflineCityIndex.lookup(GeoCoordinate(latitude: 40.7128, longitude: -74.006)!))
        #expect(newYork.contains("美国") && newYork.contains("纽约"))
        // Small worldwide travel destinations below the old 15,000 cutoff resolve too.
        let ushuaia = try #require(OfflineCityIndex.lookup(GeoCoordinate(latitude: -54.8019, longitude: -68.3030)!))
        #expect(ushuaia.contains("阿根廷") && ushuaia.contains("乌斯怀亚"))
        let hofn = try #require(OfflineCityIndex.lookup(GeoCoordinate(latitude: 64.2539, longitude: -15.2082)!))
        #expect(hofn.contains("冰岛") && hofn.contains("赫本"))
        let zermatt = try #require(OfflineCityIndex.lookup(GeoCoordinate(latitude: 46.0207, longitude: 7.7491)!))
        #expect(zermatt.contains("瑞士") && zermatt.contains("采尔马特"))
        // A point in the open Pacific is beyond the nearest-city threshold.
        #expect(OfflineCityIndex.lookup(GeoCoordinate(latitude: 0, longitude: -140)!) == nil)
    }
}
