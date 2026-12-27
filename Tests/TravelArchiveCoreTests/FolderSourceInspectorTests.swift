import Foundation
import Testing
@testable import TravelArchiveCore

@Suite struct FolderSourceInspectorTests {
    private func touch(_ url: URL, _ bytes: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: url)
    }

    @Test func countsMediaSeparatesLrfAndFindsSiblingCameraVolumes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FsiTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let volumes = root.appendingPathComponent("Volumes")
        try touch(volumes.appendingPathComponent("SD_Card/DCIM/100MEDIA/DJI_20261216075713_0001_D.MP4"), 500)
        try touch(volumes.appendingPathComponent("SD_Card/DCIM/100MEDIA/DJI_20261216075713_0001_D.LRF"), 50)
        try touch(volumes.appendingPathComponent("SD_Card/DCIM/100MEDIA/DJI_20261216075713_0001_D.THM"), 2)
        try touch(volumes.appendingPathComponent("SD_Card/DCIM/100MEDIA/IMG_1.HEIC"), 100)
        try touch(volumes.appendingPathComponent("OsmoAction/DCIM/100MEDIA/DJI_20261215052332_0001_D.MP4"), 1000)
        try touch(volumes.appendingPathComponent("OsmoAction/DCIM/100MEDIA/DJI_20261215052332_0001_D.LRF"), 120)
        try touch(volumes.appendingPathComponent("Macintosh HD/DCIM/x.MP4"), 999)

        let r = FolderSourceInspector.inspect(source: volumes.appendingPathComponent("SD_Card"), volumesRoot: volumes)
        #expect(r.mediaCount == 2)
        #expect(r.videoCount == 1)
        #expect(r.mediaBytes == 600)
        #expect(r.lrfCount == 1 && r.lrfBytes == 50)
        #expect(r.otherIgnoredCount == 1)
        #expect(r.siblingCameraVolumes.map(\.name) == ["OsmoAction"])
        if let first = r.siblingCameraVolumes.first { #expect(first.videoCount == 1 && first.mediaBytes == 1000) }

        // Selecting a subfolder inside SD_Card must not list SD_Card itself as a sibling.
        let sub = FolderSourceInspector.inspect(source: volumes.appendingPathComponent("SD_Card/DCIM"), volumesRoot: volumes)
        #expect(sub.mediaCount == 2)
        #expect(sub.siblingCameraVolumes.map(\.name) == ["OsmoAction"])
    }
}
