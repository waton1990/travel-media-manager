import Foundation

/// Single extension allowlist shared by folder scanning, archiving and the
/// public iPhone catalog. Sidecar/proxy files (AAE, XMP, LRF, LRV, THM, …)
/// are intentionally absent so they are ignored instead of imported.
public enum MediaFormats {
    public static let extensionKinds: [String: MediaKind] = [
        // Photos, including iPhone HEIC/ProRAW and common camera RAW formats.
        "jpg": .photo, "jpeg": .photo, "jpe": .photo,
        "heic": .photo, "heif": .photo, "hif": .photo,
        "png": .photo, "gif": .photo, "webp": .photo, "avif": .photo,
        "tif": .photo, "tiff": .photo,
        "dng": .photo,
        "cr2": .photo, "cr3": .photo, "crw": .photo,
        "nef": .photo, "nrw": .photo,
        "arw": .photo, "srf": .photo, "sr2": .photo,
        "raf": .photo, "rw2": .photo, "orf": .photo, "pef": .photo, "rwl": .photo,
        "3fr": .photo, "erf": .photo, "mrw": .photo, "x3f": .photo,
        "iiq": .photo, "mos": .photo, "fff": .photo,
        // Videos from iPhone, action cameras and interchangeable-lens cameras.
        "mp4": .video, "mov": .video, "m4v": .video,
        "mts": .video, "m2ts": .video, "3gp": .video, "3g2": .video,
        "avi": .video, "mpg": .video, "mpeg": .video, "ts": .video, "m2v": .video,
        "webm": .video, "mkv": .video, "mxf": .video, "insv": .video,
        // Audio (folder sources only; the iPhone photo catalog never selects it).
        "aac": .audio, "m4a": .audio, "wav": .audio, "mp3": .audio,
        "aiff": .audio, "aif": .audio, "caf": .audio, "flac": .audio
    ]

    public static let supportedExtensions: Set<String> = Set(extensionKinds.keys)

    public static func kind(forFilename name: String) -> MediaKind? {
        extensionKinds[(name as NSString).pathExtension.lowercased()]
    }
}
