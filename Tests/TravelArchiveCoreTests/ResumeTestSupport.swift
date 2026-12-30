import Foundation

func resumeHiddenNames(in directory: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: directory.path)
        .filter { $0.hasPrefix(".travelarchive-") }
        .sorted()
}

func resumeVisibleNames(in directory: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: directory.path)
        .filter { !$0.hasPrefix(".travelarchive-") }
        .sorted()
}

func resumeTempFiles(in directory: URL) throws -> [URL] {
    try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasPrefix(".travelarchive-") && $0.lastPathComponent.contains(".partial") }
}
