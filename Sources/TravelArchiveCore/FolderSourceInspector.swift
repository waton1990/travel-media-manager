import Foundation

public struct FolderSourceVolume: Equatable, Sendable, Identifiable {
    public let url: URL
    public var id: String { url.path }
    public let name: String
    public let mediaCount: Int
    public let mediaBytes: Int64
    public let videoCount: Int

    public init(url: URL, name: String, mediaCount: Int, mediaBytes: Int64, videoCount: Int) {
        self.url = url; self.name = name; self.mediaCount = mediaCount; self.mediaBytes = mediaBytes; self.videoCount = videoCount
    }
}

public struct FolderSourceInspection: Equatable, Sendable {
    public let mediaCount: Int
    public let mediaBytes: Int64
    public let videoCount: Int
    public let lrfCount: Int
    public let lrfBytes: Int64
    public let otherIgnoredCount: Int
    public let siblingCameraVolumes: [FolderSourceVolume]

    public init(mediaCount: Int, mediaBytes: Int64, videoCount: Int, lrfCount: Int, lrfBytes: Int64,
                otherIgnoredCount: Int, siblingCameraVolumes: [FolderSourceVolume]) {
        self.mediaCount = mediaCount; self.mediaBytes = mediaBytes; self.videoCount = videoCount
        self.lrfCount = lrfCount; self.lrfBytes = lrfBytes; self.otherIgnoredCount = otherIgnoredCount
        self.siblingCameraVolumes = siblingCameraVolumes
    }

    public var hasCameraMedia: Bool { mediaCount > 0 }
}

/// Fast read-only file-size census of a folder source and sibling camera
/// volumes. Never opens media content or reads EXIF/video metadata.
public enum FolderSourceInspector {
    public static func inspect(source: URL, volumesRoot: URL = URL(fileURLWithPath: "/Volumes")) -> FolderSourceInspection {
        let census = countMedia(under: source)
        let sourceStandard = source.standardizedFileURL.path
        var siblings: [FolderSourceVolume] = []
        let fileManager = FileManager.default
        if let entries = try? fileManager.contentsOfDirectory(at: volumesRoot, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) {
            for entry in entries {
                let path = entry.standardizedFileURL.path
                // Skip the selected folder itself and any ancestor/descendant of it on the same mount point.
                if path == sourceStandard || sourceStandard.hasPrefix(path + "/") || path.hasPrefix(sourceStandard + "/") { continue }
                guard let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                      values.isDirectory == true, values.isSymbolicLink != true else { continue }
                let isLocalSystemVolume = entry.lastPathComponent == "Macintosh HD" || entry.lastPathComponent == "Recovery"
                if isLocalSystemVolume { continue }
                // Only camera-like roots get walked. This avoids enumerating
                // personal hard drives that happen to sit under /Volumes.
                var isDir: ObjCBool = false
                guard fileManager.fileExists(atPath: entry.appendingPathComponent("DCIM").path, isDirectory: &isDir),
                      isDir.boolValue else { continue }
                let sub = countMedia(under: entry, maxFiles: 5_000)
                guard sub.mediaCount > 0 else { continue }
                siblings.append(FolderSourceVolume(url: entry, name: entry.lastPathComponent, mediaCount: sub.mediaCount,
                                                   mediaBytes: sub.mediaBytes, videoCount: sub.videoCount))
            }
        }
        siblings.sort { $0.mediaBytes > $1.mediaBytes }
        return FolderSourceInspection(mediaCount: census.mediaCount, mediaBytes: census.mediaBytes,
            videoCount: census.videoCount, lrfCount: census.lrfCount, lrfBytes: census.lrfBytes,
            otherIgnoredCount: census.otherIgnoredCount, siblingCameraVolumes: siblings)
    }

    private static func countMedia(under root: URL, maxFiles: Int = 200_000) -> (mediaCount: Int, mediaBytes: Int64, videoCount: Int, lrfCount: Int, lrfBytes: Int64, otherIgnoredCount: Int, djiFilenameCount: Int) {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return (0, 0, 0, 0, 0, 0, 0)
        }
        var mediaCount = 0, videoCount = 0, lrfCount = 0, otherIgnored = 0, djiCount = 0
        var mediaBytes: Int64 = 0, lrfBytes: Int64 = 0
        while let url = enumerator.nextObject() as? URL {
            let name = url.lastPathComponent
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            if values.isDirectory == true {
                if values.isSymbolicLink == true || name == "MISC" || name == "LOST+FOUND" { enumerator.skipDescendants() }
                continue
            }
            if values.isSymbolicLink == true { continue }
            guard values.isRegularFile == true else { continue }
            if mediaCount >= maxFiles { break }
            let size = Int64(values.fileSize ?? 0)
            let ext = (name as NSString).pathExtension.lowercased()
            if ext == "lrf" {
                lrfCount += 1; lrfBytes += size
            } else if let kind = MediaFormats.kind(forFilename: name) {
                mediaCount += 1; mediaBytes += size
                if kind == .video { videoCount += 1 }
                if name.uppercased().hasPrefix("DJI_") { djiCount += 1 }
            } else {
                otherIgnored += 1
            }
        }
        return (mediaCount, mediaBytes, videoCount, lrfCount, lrfBytes, otherIgnored, djiCount)
    }
}
