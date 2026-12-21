import Foundation
import Darwin
import CryptoKit

public enum ArchiveKind: String, Codable, Sendable {
    case folder
    case iphone
}

/// Read-only description of a resumable archive found in the target folder.
public struct ArchiveResumeStatus: Sendable, Equatable {
    public let completedFiles: Int
    public let totalFiles: Int
    public let completedBytes: Int64
    public let retainedBytes: Int64
    public let totalBytes: Int64
    public var hasProgress: Bool { completedFiles > 0 || retainedBytes > 0 }

    public init(completedFiles: Int, totalFiles: Int, completedBytes: Int64, retainedBytes: Int64, totalBytes: Int64) {
        self.completedFiles = completedFiles
        self.totalFiles = totalFiles
        self.completedBytes = completedBytes
        self.retainedBytes = retainedBytes
        self.totalBytes = totalBytes
    }
}

/// One file entry in the hidden resume journal. All fields are re-validated
/// before use; the journal lives in the user-selected destination and is
/// treated as untrusted input on every resume.
struct ResumeEntry: Codable, Equatable {
    enum State: String, Codable {
        case partial
        case staged
        case committed
    }
    var state: State
    var size: Int64
    var tempName: String?
    var tempDevice: Int64?
    var tempInode: UInt64?
    var transferredBytes: Int64
    var digest: String
}

struct ArchiveResumeJournal: Codable, Equatable {
    static let currentVersion = 1
    var version: Int = ArchiveResumeJournal.currentVersion
    var kind: ArchiveKind
    var name: String
    var start: String
    var end: String
    var entries: [String: ResumeEntry] = [:]

    init(kind: ArchiveKind, name: String, start: CaptureDay, end: CaptureDay) {
        self.kind = kind
        self.name = name
        self.start = start.description
        self.end = end.description
    }

    func matches(kind expectedKind: ArchiveKind, name expectedName: String,
                 start expectedStart: CaptureDay, end expectedEnd: CaptureDay) -> Bool {
        version == Self.currentVersion && kind == expectedKind && name == expectedName &&
            start == expectedStart.description && end == expectedEnd.description
    }

    func isValid() -> Bool {
        guard version == Self.currentVersion, DeviceMediaPlanner.hasSafeName(name),
              CaptureDay(start) != nil, CaptureDay(end) != nil, entries.count <= 100_000 else { return false }
        for (fileName, entry) in entries {
            guard DeviceMediaPlanner.hasSafeName(fileName), entry.size > 0, entry.size <= Int64.max / 2,
                  entry.transferredBytes >= 0, entry.transferredBytes <= entry.size,
                  ResumeStore.isValidHexDigest(entry.digest, allowEmpty: entry.state == .partial && entry.transferredBytes == 0)
            else { return false }
            switch entry.state {
            case .committed:
                guard entry.tempName == nil, entry.tempDevice == nil, entry.tempInode == nil,
                      entry.transferredBytes == entry.size, entry.digest.count == 64 else { return false }
            case .staged:
                guard let tempName = entry.tempName, ResumeStore.isValidTempName(tempName),
                      let device = entry.tempDevice, device >= 0,
                      let inode = entry.tempInode, inode > 0,
                      entry.transferredBytes == entry.size, entry.digest.count == 64 else { return false }
            case .partial:
                guard let tempName = entry.tempName, ResumeStore.isValidTempName(tempName),
                      let device = entry.tempDevice, device >= 0,
                      let inode = entry.tempInode, inode > 0 else { return false }
            }
        }
        return true
    }

    func isCompatible(plan: [DeviceMediaItem]) -> Bool {
        var sizes: [String: Int64] = [:]
        for file in plan { sizes[file.name] = file.size }
        return entries.allSatisfy { name, entry in sizes[name] == entry.size }
    }

    func status(plan: [DeviceMediaItem]) -> ArchiveResumeStatus {
        var completedFiles = 0
        var completedBytes: Int64 = 0
        var retainedBytes: Int64 = 0
        var totalBytes: Int64 = 0
        var seen = Set<String>()
        for file in plan {
            guard seen.insert(file.name).inserted else { continue }
            totalBytes += file.size
            guard let entry = entries[file.name], entry.size == file.size else { continue }
            switch entry.state {
            case .committed:
                completedFiles += 1
                completedBytes += entry.size
                retainedBytes += entry.size
            case .staged:
                retainedBytes += entry.size
            case .partial:
                retainedBytes += entry.transferredBytes
            }
        }
        return ArchiveResumeStatus(completedFiles: completedFiles, totalFiles: seen.count,
                                   completedBytes: completedBytes, retainedBytes: retainedBytes, totalBytes: totalBytes)
    }
}

enum ResumeStore {
    static let journalName = ".travelarchive-journal.json"
    private static let maximumJournalBytes = 16 * 1024 * 1024

    static func isValidHexDigest(_ value: String, allowEmpty: Bool = false) -> Bool {
        if value.isEmpty { return allowEmpty }
        return value.count == 64 && value.utf8.allSatisfy { byte in
            (byte >= 48 && byte <= 57) || (byte >= 97 && byte <= 102)
        }
    }

    static func isValidTempName(_ name: String) -> Bool {
        let prefix = ".travelarchive-"
        guard name.hasPrefix(prefix) else { return false }
        let rest = name.dropFirst(prefix.count)
        let uuidCount = 36
        guard rest.count > uuidCount else { return false }
        let end = rest.index(rest.startIndex, offsetBy: uuidCount)
        let identifier = rest[..<end]
        guard identifier.allSatisfy({ $0.isHexDigit || $0 == "-" }) else { return false }
        let tail = rest[end...]
        guard tail.hasPrefix(".partial") else { return false }
        let suffix = tail.dropFirst(".partial".count)
        if suffix.isEmpty { return true }
        guard suffix.first == "." else { return false }
        let extensionPart = suffix.dropFirst()
        return (1...16).contains(extensionPart.count) &&
            extensionPart.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    static func load(in directoryFD: Int32) throws -> ArchiveResumeJournal? {
        let fd = openat(directoryFD, journalName, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT { return nil }
            throw PathPolicy.systemError("无法读取断点记录")
        }
        defer { close(fd) }
        let snapshot = try PathPolicy.snapshot(fd, name: journalName)
        guard snapshot.size > 0, snapshot.size <= Int64(maximumJournalBytes) else {
            throw ArchiveError.invalid("断点记录为空或过大，无法恢复。")
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress!, $0.count) }
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw PathPolicy.systemError("无法读取断点记录") }
            if count == 0 { break }
            data.append(buffer, count: count)
            guard data.count <= maximumJournalBytes else { throw ArchiveError.invalid("断点记录过大，无法恢复。") }
        }
        guard let journal = try? JSONDecoder().decode(ArchiveResumeJournal.self, from: data), journal.isValid() else {
            throw ArchiveError.invalid("断点记录已损坏或格式无效，无法恢复。")
        }
        return journal
    }

    static func save(_ journal: ArchiveResumeJournal, in directoryFD: Int32) throws {
        guard journal.isValid() else { throw ArchiveError.invalid("断点记录无效。") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(journal)
        guard data.count <= maximumJournalBytes else { throw ArchiveError.invalid("断点记录过大。") }
        let temporaryName = ".travelarchive-journal-\(UUID().uuidString).tmp"
        let fd = openat(directoryFD, temporaryName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard fd >= 0 else { throw PathPolicy.systemError("无法写入断点记录") }
        var renamed = false
        defer {
            close(fd)
            if !renamed { _ = unlinkat(directoryFD, temporaryName, 0) }
        }
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let written = Darwin.write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else { throw PathPolicy.systemError("无法写入断点记录") }
                offset += written
            }
        }
        guard fsync(fd) == 0 else { throw PathPolicy.systemError("无法保存断点记录") }
        guard renameat(directoryFD, temporaryName, directoryFD, journalName) == 0 else {
            throw PathPolicy.systemError("无法保存断点记录")
        }
        renamed = true
        _ = fsync(directoryFD)
    }

    static func removeJournal(in directoryFD: Int32) {
        _ = unlinkat(directoryFD, journalName, 0)
        _ = fsync(directoryFD)
    }

    /// Removes a retained temporary file only when it is still the exact
    /// regular inode recorded in the journal. Anything else is left untouched.
    @discardableResult
    static func removeOwnedTemp(name: String?, device: Int64?, inode: UInt64?, in directoryFD: Int32) -> Bool {
        guard let name, isValidTempName(name), let device, let inode, device >= 0, inode > 0 else { return false }
        var info = stat()
        guard fstatat(directoryFD, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              Int64(info.st_dev) == device, UInt64(info.st_ino) == inode else { return false }
        return unlinkat(directoryFD, name, 0) == 0
    }

    /// Fallback cleanup for a corrupt or missing journal: only regular files
    /// whose names match our strict temporary-name pattern are removed.
    static func removeAllTempArtifacts(in directoryFD: Int32) {
        let copyFD = dup(directoryFD)
        guard copyFD >= 0 else { return }
        guard let stream = fdopendir(copyFD) else { close(copyFD); return }
        defer { closedir(stream) }
        while let entry = readdir(stream) {
            var rawName = entry.pointee.d_name
            let name = withUnsafePointer(to: &rawName) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
            }
            guard isValidTempName(name) else { continue }
            var info = stat()
            guard fstatat(directoryFD, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                  (info.st_mode & S_IFMT) == S_IFREG else { continue }
            _ = unlinkat(directoryFD, name, 0)
        }
    }

    /// Opens a retained temporary file with O_NOFOLLOW and checks its recorded
    /// inode. Returns nil when the path no longer exists, allowing a safe restart;
    /// a replaced path or a symlink throws instead of being touched.
    static func openOwnedTemp(in directoryFD: Int32, name: String, device: Int64, inode: UInt64) throws -> Int32? {
        guard isValidTempName(name) else { throw ArchiveError.invalid("断点临时文件名无效。") }
        let fd = openat(directoryFD, name, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            if errno == ENOENT { return nil }
            throw PathPolicy.systemError("无法打开断点临时文件")
        }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            close(fd)
            throw ArchiveError.invalid("断点临时文件不是普通文件。")
        }
        guard Int64(info.st_dev) == device, UInt64(info.st_ino) == inode else {
            close(fd)
            throw ArchiveError.invalid("断点临时文件已被替换，请放弃断点或更换保存位置。")
        }
        return fd
    }
}

enum ResumeTarget {
    case absent
    case resumable(ArchiveResumeJournal)

    /// Only an existing directory with a valid journal for this exact request
    /// may be resumed; every other existing target keeps the original refusal.
    static func inspect(folderName: String, kind: ArchiveKind, name: String,
                        start: CaptureDay, end: CaptureDay, in destinationFD: Int32) throws -> ResumeTarget {
        var info = stat()
        if fstatat(destinationFD, folderName, &info, AT_SYMLINK_NOFOLLOW) != 0 {
            guard errno == ENOENT else { throw PathPolicy.systemError("无法检查旅行文件夹") }
            return .absent
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR else {
            throw ArchiveError.invalid("旅行文件夹已存在，请修改旅行名称或保存位置。")
        }
        let targetFD = openat(destinationFD, folderName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard targetFD >= 0 else {
            throw ArchiveError.invalid("旅行文件夹已存在，请修改旅行名称或保存位置。")
        }
        defer { close(targetFD) }
        guard let journal = try? ResumeStore.load(in: targetFD),
              journal.matches(kind: kind, name: name, start: start, end: end) else {
            throw ArchiveError.invalid("旅行文件夹已存在，请修改旅行名称或保存位置。")
        }
        return .resumable(journal)
    }
}

/// Small shared helpers for journal paths and file hashes.
enum ResumeIO {
    struct TempFile {
        let fd: Int32
        let name: String
        let device: Int64
        let inode: UInt64
    }

    static func createTemp(in directoryFD: Int32, extensionName: String) throws -> TempFile {
        let allowed = extensionName.lowercased().unicodeScalars.filter { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar))
        }
        let suffix = allowed.isEmpty ? "" : "." + String(String.UnicodeScalarView(allowed.prefix(16)))
        let name = ".travelarchive-\(UUID().uuidString).partial\(suffix)"
        guard ResumeStore.isValidTempName(name) else { throw ArchiveError.invalid("无法生成断点临时文件名。") }
        let fd = openat(directoryFD, name, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard fd >= 0 else { throw PathPolicy.systemError("无法创建临时文件") }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            close(fd)
            _ = unlinkat(directoryFD, name, 0)
            throw PathPolicy.systemError("无法读取临时文件状态")
        }
        return TempFile(fd: fd, name: name, device: Int64(info.st_dev), inode: UInt64(info.st_ino))
    }

    /// Hashes exactly `length` leading bytes from the current file position 0.
    static func hashPrefix(fd: Int32, length: Int64, name: String) throws -> (hex: String, hasher: SHA256) {
        guard length >= 0, lseek(fd, 0, SEEK_SET) == 0 else { throw PathPolicy.systemError("无法读取断点临时文件：\(name)") }
        var hasher = SHA256()
        var remaining = length
        var buffer = [UInt8](repeating: 0, count: 262_144)
        while remaining > 0 {
            let want = Int(min(Int64(buffer.count), remaining))
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress!, want) }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw ArchiveError.invalid("断点临时文件读取不完整：\(name)") }
            hasher.update(data: Data(buffer[0..<count]))
            remaining -= Int64(count)
        }
        let copy = hasher
        return (ResumeStore.hex(copy.finalize()), hasher)
    }
}
