import Foundation
import Darwin
import CryptoKit

public enum DeviceArchiveEngine {
    private static let chunkSize = 1_048_576
    private static let checkpointBytes: Int64 = 8 * 1_048_576
    private static let spaceMargin: Int64 = 10 * 1_048_576

    /// Performs only read-only checks. No folder is created until archive starts.
    /// An existing target folder is accepted only when it holds a valid resume
    /// journal for this exact request.
    public static func validateDestination(for request: DeviceArchiveRequest, requiredBytes: Int64 = 0) throws {
        try request.validateBasics()
        guard requiredBytes >= 0, requiredBytes <= Int64.max - spaceMargin else { throw ArchiveError.invalid("素材大小无效或过大。") }
        let destination = try PathPolicy.canonicalDirectory(request.destination)
        let fd = try PathPolicy.openDirectory(destination)
        defer { close(fd) }
        _ = try ResumeTarget.inspect(folderName: request.folderName, kind: .iphone, name: request.name,
                                     start: request.start, end: request.end, in: fd)
        guard faccessat(fd, ".", W_OK | X_OK, 0) == 0 else { throw ArchiveError.invalid("保存位置不可写，请选择其他文件夹。") }
        let values = try destination.resourceValues(forKeys: [.volumeIsReadOnlyKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        guard values.volumeIsReadOnly != true else { throw ArchiveError.invalid("保存位置是只读存储。") }
        let available = values.volumeAvailableCapacity.map(Int64.init) ?? values.volumeAvailableCapacityForImportantUsage
        guard let available, available >= 0 else { throw ArchiveError.invalid("无法确认保存位置的可用空间，请重新连接或更换保存位置。") }
        guard available >= requiredBytes + spaceMargin else { throw ArchiveError.invalid("保存位置空间不足，需要容纳全部素材并保留至少 10 MB 余量。") }
    }

    public static func resumeStatus(for report: DeviceScanReport) -> ArchiveResumeStatus? {
        let request = report.request
        guard let destination = try? PathPolicy.canonicalDirectory(request.destination),
              let destinationFD = try? PathPolicy.openDirectory(destination) else { return nil }
        defer { close(destinationFD) }
        let targetFD = openat(destinationFD, request.folderName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard targetFD >= 0 else { return nil }
        defer { close(targetFD) }
        guard let journal = try? ResumeStore.load(in: targetFD),
              journal.matches(kind: .iphone, name: request.name, start: request.start, end: request.end) else { return nil }
        guard journal.isCompatible(plan: report.files) else { return nil }
        let status = journal.status(plan: report.files)
        return status.hasProgress ? status : nil
    }

    public static func discardResume(for report: DeviceScanReport) throws {
        let request = report.request
        try request.validateBasics()
        guard let destination = try? PathPolicy.canonicalDirectory(request.destination),
              let destinationFD = try? PathPolicy.openDirectory(destination) else { return }
        defer { close(destinationFD) }
        try PathPolicy.confirmDirectory(request.destination, fd: destinationFD)
        let targetFD = openat(destinationFD, request.folderName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard targetFD >= 0 else { return }
        var closeTarget = true
        defer { if closeTarget { close(targetFD) } }
        if let journal = try? ResumeStore.load(in: targetFD) {
            for name in journal.entries.keys.sorted() {
                guard let entry = journal.entries[name], entry.state != .committed else { continue }
                ResumeStore.removeOwnedTemp(name: entry.tempName, device: entry.tempDevice, inode: entry.tempInode, in: targetFD)
            }
        } else {
            ResumeStore.removeAllTempArtifacts(in: targetFD)
        }
        ResumeStore.removeJournal(in: targetFD)
        close(targetFD)
        closeTarget = false
        _ = unlinkat(destinationFD, request.folderName, AT_REMOVEDIR)
    }

    /// Preparation fixes the selected catalog entries before this operation.
    /// The provider validates those originals once before copying and once after
    /// all transfers; later catalog classification updates do not change the plan.
    /// Interrupted or failed transfers keep a hidden journal and temp files so
    /// the next archive call resumes from the last verified byte.
    public static func archive(
        report: DeviceScanReport,
        read: @escaping @Sendable (DeviceMediaItem, Int64, Int) async throws -> Data,
        validate: @escaping @Sendable () async throws -> Void,
        verifyLivePhoto: (@Sendable (URL, URL) async throws -> Void)? = nil,
        progress: @escaping @Sendable (ArchiveProgress) -> Void = { _ in }
    ) async throws -> ArchiveResult {
        var completedFiles = 0
        var targetURL: URL?
        var currentFile = ""
        do {
            try Task.checkCancellation()
            guard report.canArchive else { throw ArchiveError.invalid("没有可归档的照片或视频，或预览中仍有未解决的问题。") }
            let checked = try DeviceMediaPlanner.scan(items: report.files, request: report.request, deviceID: report.deviceID,
                                                     deviceName: report.deviceName, livePhotoImportMode: report.livePhotoImportMode)
            guard checked.canArchive, checked.files.count == report.files.count,
                  report.files.allSatisfy({ $0.captureDay != nil }) else { throw ArchiveError.invalid("归档清单无效或关联素材不完整，请重新扫描。") }
            let groups = try archiveGroups(checked.files, mode: report.livePhotoImportMode)
            let total = checked.totalBytes
            try validateDestination(for: report.request, requiredBytes: total)
            let destination = try PathPolicy.canonicalDirectory(report.request.destination)
            let destinationFD = try PathPolicy.openDirectory(destination)
            defer { close(destinationFD) }
            try PathPolicy.confirmDirectory(report.request.destination, fd: destinationFD)
            try await validate()
            try Task.checkCancellation()
            try PathPolicy.confirmDirectory(report.request.destination, fd: destinationFD)
            let targetState = try ResumeTarget.inspect(folderName: report.request.folderName, kind: .iphone,
                                                       name: report.request.name, start: report.request.start,
                                                       end: report.request.end, in: destinationFD)
            let targetFD: Int32
            var journal: ArchiveResumeJournal
            switch targetState {
            case .absent:
                guard mkdirat(destinationFD, report.request.folderName, mode_t(0o700)) == 0 else {
                    if errno == EEXIST { throw ArchiveError.invalid("旅行文件夹已存在，请修改旅行名称或保存位置。") }
                    throw PathPolicy.systemError("无法创建旅行文件夹")
                }
                targetFD = openat(destinationFD, report.request.folderName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard targetFD >= 0 else { throw PathPolicy.systemError("无法打开新建的旅行文件夹") }
                journal = ArchiveResumeJournal(kind: .iphone, name: report.request.name,
                                               start: report.request.start, end: report.request.end)
            case .resumable(let existing):
                targetFD = openat(destinationFD, report.request.folderName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard targetFD >= 0 else { throw ArchiveError.invalid("旅行文件夹已存在，请修改旅行名称或保存位置。") }
                journal = existing
            }
            defer { close(targetFD) }
            targetURL = report.request.targetURL
            try confirmTarget(report.request.folderName, parent: destinationFD, target: targetFD)
            try reconcile(checked.files, journal: &journal, targetFD: targetFD)
            try ResumeStore.save(journal, in: targetFD)

            var copiedFiles = 0
            var completedWork: Int64 = 0
            for file in checked.files {
                guard let entry = journal.entries[file.name], entry.size == file.size else { continue }
                switch entry.state {
                case .committed:
                    completedFiles += 1
                    copiedFiles += 1
                    completedWork += file.size * 2
                case .staged:
                    copiedFiles += 1
                    completedWork += file.size
                case .partial:
                    completedWork += entry.transferredBytes
                }
            }
            if completedFiles + copiedFiles > 0 || completedWork > 0 {
                progress(ArchiveProgress(stage: .copying, currentFile: "", completedFiles: completedFiles,
                                         totalFiles: checked.files.count, completedBytes: completedWork,
                                         totalBytes: total * 2, copiedFiles: copiedFiles))
            }
            for group in groups {
                for file in group {
                    currentFile = file.name
                    try Task.checkCancellation()
                    try PathPolicy.confirmDirectory(report.request.destination, fd: destinationFD)
                    try confirmTarget(report.request.folderName, parent: destinationFD, target: targetFD)
                    if let entry = journal.entries[file.name], entry.state == .staged || entry.state == .committed {
                        continue
                    }
                    let startCopied = journal.entries[file.name]?.transferredBytes ?? 0
                    try await copyOneResumable(
                        file, request: report.request, destinationFD: destinationFD, targetFD: targetFD,
                        journal: &journal, copiedFiles: copiedFiles, totalFiles: checked.files.count,
                        completedFiles: completedFiles, completedWork: completedWork,
                        startCopied: startCopied, totalWork: total * 2, read: read, progress: progress)
                    copiedFiles += 1
                    completedWork += file.size - startCopied
                    progress(ArchiveProgress(stage: .copying, currentFile: file.name, completedFiles: completedFiles,
                                             totalFiles: checked.files.count, completedBytes: completedWork,
                                             totalBytes: total * 2, copiedFiles: copiedFiles))
                }
            }
            // This is the last device-wide originals check. It does not reopen
            // the Photos indexes, and no local verification starts before it.
            currentFile = ""
            progress(ArchiveProgress(stage: .verifying, currentFile: "复制完成，正在核对原件状态…", completedFiles: completedFiles,
                                     totalFiles: checked.files.count, completedBytes: completedWork,
                                     totalBytes: total * 2, copiedFiles: copiedFiles))
            try Task.checkCancellation()
            try await validate()
            try Task.checkCancellation()
            for group in groups {
                let names = group.map(\.name)
                if names.allSatisfy({ journal.entries[$0]?.state == .committed }) { continue }
                var staged: [StagedFile] = []
                defer { for entry in staged { close(entry.fd) } }
                var newlyVerified = 0
                for file in group {
                    guard let entry = journal.entries[file.name] else {
                        throw ArchiveError.invalid("归档清单状态不一致，请重新扫描：\(file.name)")
                    }
                    if entry.state == .committed { continue }
                    guard entry.state == .staged, let tempName = entry.tempName,
                          let device = entry.tempDevice, let inode = entry.tempInode else {
                        throw ArchiveError.invalid("归档清单缺少已复制的素材，请重新扫描：\(file.name)")
                    }
                    currentFile = file.name
                    try Task.checkCancellation()
                    let fd = try openStagedTemp(in: targetFD, name: tempName, device: device, inode: inode, file: file)
                    let snapshot = try PathPolicy.snapshot(fd, name: file.name)
                    let stagedEntry = StagedFile(file: file, temporaryName: tempName, fd: fd, snapshot: snapshot)
                    do {
                        try verifyStaged(stagedEntry, digest: entry.digest, request: report.request,
                                         destinationFD: destinationFD, targetFD: targetFD,
                                         completedFiles: completedFiles, totalFiles: checked.files.count,
                                         completedWork: completedWork, totalWork: total * 2, progress: progress)
                    } catch is StagedCorruption {
                        close(fd)
                        ResumeStore.removeOwnedTemp(name: tempName, device: device, inode: inode, in: targetFD)
                        journal.entries[file.name] = nil
                        try? ResumeStore.save(journal, in: targetFD)
                        throw ArchiveError.invalid("暂存分片校验失败：\(file.name)，已丢弃该分片；请重新开始归档以重新复制。")
                    } catch {
                        close(fd)
                        throw error
                    }
                    staged.append(stagedEntry)
                    completedWork += file.size
                    newlyVerified += 1
                }
                currentFile = group.map(\.name).joined(separator: "、")
                try confirmStaged(staged, request: report.request, destinationFD: destinationFD, targetFD: targetFD)
                if group.count == 2 {
                    let photo = group.first { $0.kind == .photo }!
                    let video = group.first { $0.kind == .video }!
                    func url(_ file: DeviceMediaItem) -> URL {
                        let name = journal.entries[file.name]?.state == .committed ? file.name : (journal.entries[file.name]?.tempName ?? file.name)
                        return report.request.targetURL.appendingPathComponent(name)
                    }
                    let photoURL = url(photo), videoURL = url(video)
                    if let verifyLivePhoto {
                        try await verifyLivePhoto(photoURL, videoURL)
                    } else {
                        try await LivePhotoPairVerifier.verify(photoURL: photoURL, videoURL: videoURL)
                    }
                }
                try Task.checkCancellation()
                try confirmStaged(staged, request: report.request, destinationFD: destinationFD, targetFD: targetFD)
                try commitStaged(staged, request: report.request, parentFD: destinationFD, targetFD: targetFD)
                for entry in staged {
                    if var record = journal.entries[entry.file.name] {
                        record.state = .committed
                        record.tempName = nil
                        record.tempDevice = nil
                        record.tempInode = nil
                        record.transferredBytes = entry.file.size
                        journal.entries[entry.file.name] = record
                    }
                }
                try? ResumeStore.save(journal, in: targetFD)
                completedFiles += newlyVerified
                progress(ArchiveProgress(stage: .verifying, currentFile: currentFile, completedFiles: completedFiles,
                                         totalFiles: checked.files.count, completedBytes: completedWork,
                                         totalBytes: total * 2, copiedFiles: copiedFiles))
            }
            try PathPolicy.confirmDirectory(report.request.destination, fd: destinationFD)
            try confirmTarget(report.request.folderName, parent: destinationFD, target: targetFD)
            guard journal.entries.values.allSatisfy({ $0.state == .committed }) else {
                throw ArchiveError.invalid("归档清单尚未全部校验完成，请重新开始归档。")
            }
            ResumeStore.removeJournal(in: targetFD)
            progress(ArchiveProgress(stage: .verifying, currentFile: "", completedFiles: checked.files.count,
                                     totalFiles: checked.files.count, completedBytes: total * 2,
                                     totalBytes: total * 2, copiedFiles: checked.files.count))
            return ArchiveResult(targetURL: report.request.targetURL, fileCount: checked.files.count, totalBytes: total)
        } catch {
            let reason = error is CancellationError ? "归档已取消。" : error.localizedDescription
            throw ArchiveFailure(message: currentFile.isEmpty ? reason : "\(reason)\n当时处理的素材：\(currentFile)",
                                 completedFiles: completedFiles, targetURL: targetURL)
        }
    }

    private struct CopiedFile {
        let file: DeviceMediaItem
        let temporaryName: String
        let snapshot: FileSnapshot
        let digest: String
    }

    struct StagedFile {
        let file: DeviceMediaItem
        let temporaryName: String
        let fd: Int32
        let snapshot: FileSnapshot
    }

    private enum FinalCheck {
        case matches
        case missing
        case mismatch
    }

    private struct StagedCorruption: Error {}

    private static func reconcile(_ files: [DeviceMediaItem], journal: inout ArchiveResumeJournal, targetFD: Int32) throws {
        let plan = Dictionary(uniqueKeysWithValues: files.map { ($0.name, $0) })
        for name in journal.entries.keys.sorted() {
            guard let entry = journal.entries[name] else { continue }
            guard let file = plan[name], entry.size == file.size else {
                throw ArchiveError.invalid("断点记录与当前选择不一致：\(name)，请保持上次选择，或先放弃断点后重新开始。")
            }
            switch entry.state {
            case .committed:
                switch verifyFinal(name: name, file: file, entry: entry, targetFD: targetFD) {
                case .matches: break
                case .missing: journal.entries[name] = nil
                case .mismatch: throw ArchiveError.invalid("断点记录与已归档文件不一致：\(name)，请核对后更换保存位置。")
                }
            case .staged:
                switch verifyFinal(name: name, file: file, entry: entry, targetFD: targetFD) {
                case .matches:
                    var committed = entry
                    committed.state = .committed
                    committed.tempName = nil
                    committed.tempDevice = nil
                    committed.tempInode = nil
                    journal.entries[name] = committed
                case .mismatch:
                    throw ArchiveError.invalid("断点记录与已归档文件不一致：\(name)，请核对后更换保存位置。")
                case .missing:
                    if let tempName = entry.tempName, let device = entry.tempDevice, let inode = entry.tempInode,
                       let fd = try ResumeStore.openOwnedTemp(in: targetFD, name: tempName, device: device, inode: inode) {
                        close(fd)
                    } else {
                        journal.entries[name] = nil
                    }
                }
            case .partial:
                if entryExists(name, targetFD: targetFD) {
                    throw ArchiveError.invalid("旅行文件夹已存在同名素材：\(name)，不会覆盖已有文件。")
                }
            }
        }
        for file in files where journal.entries[file.name] == nil {
            if entryExists(file.name, targetFD: targetFD) {
                throw ArchiveError.invalid("旅行文件夹已存在同名素材：\(file.name)，不会覆盖已有文件。")
            }
        }
    }

    private static func verifyFinal(name: String, file: DeviceMediaItem, entry: ResumeEntry, targetFD: Int32) -> FinalCheck {
        let fd = openat(targetFD, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 { return errno == ENOENT ? .missing : .mismatch }
        defer { close(fd) }
        guard let snapshot = try? PathPolicy.snapshot(fd, name: name), snapshot.size == file.size,
              entry.digest.count == 64 else { return .mismatch }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress!, $0.count) }
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { return .mismatch }
            if count == 0 { break }
            hasher.update(data: Data(buffer[0..<count]))
        }
        let copy = hasher
        guard ResumeStore.hex(copy.finalize()) == entry.digest else { return .mismatch }
        return .matches
    }

    private static func entryExists(_ name: String, targetFD: Int32) -> Bool {
        var info = stat()
        return fstatat(targetFD, name, &info, AT_SYMLINK_NOFOLLOW) == 0
    }

    private static func digestSnapshot(_ hasher: SHA256) -> String {
        let copy = hasher
        return ResumeStore.hex(copy.finalize())
    }

    private static func copyOneResumable(
        _ file: DeviceMediaItem, request: DeviceArchiveRequest, destinationFD: Int32, targetFD: Int32,
        journal: inout ArchiveResumeJournal, copiedFiles: Int, totalFiles: Int,
        completedFiles: Int, completedWork: Int64, startCopied: Int64, totalWork: Int64,
        read: @escaping @Sendable (DeviceMediaItem, Int64, Int) async throws -> Data,
        progress: @escaping @Sendable (ArchiveProgress) -> Void
    ) async throws {
        let name = file.name
        var tempFD: Int32 = -1
        defer { if tempFD >= 0 { close(tempFD) } }
        var tempName = ""
        var copied: Int64 = 0
        var sourceHash = SHA256()
        var digest = ""
        var needsNewTemp = true

        if let entry = journal.entries[name], entry.state == .partial,
           let existingName = entry.tempName, let device = entry.tempDevice, let inode = entry.tempInode,
           let fd = try ResumeStore.openOwnedTemp(in: targetFD, name: existingName, device: device, inode: inode) {
            tempFD = fd
            tempName = existingName
            needsNewTemp = false
            var existing = try PathPolicy.snapshot(fd, name: name)
            if existing.size > entry.transferredBytes {
                guard ftruncate(fd, off_t(entry.transferredBytes)) == 0 else {
                    throw PathPolicy.systemError("无法恢复断点临时文件：\(name)")
                }
                existing = try PathPolicy.snapshot(fd, name: name)
            }
            if entry.transferredBytes > 0, existing.size == entry.transferredBytes,
               let prefix = try? ResumeIO.hashPrefix(fd: fd, length: entry.transferredBytes, name: name),
               prefix.hex == entry.digest {
                sourceHash = prefix.hasher
                copied = entry.transferredBytes
                digest = entry.digest
            } else {
                guard ftruncate(fd, 0) == 0, lseek(fd, 0, SEEK_SET) == 0 else {
                    throw PathPolicy.systemError("无法重置断点临时文件：\(name)")
                }
                sourceHash = SHA256()
                copied = 0
                digest = ""
            }
        } else if journal.entries[name]?.state == .partial {
            journal.entries[name] = nil
        }

        if needsNewTemp {
            let created = try ResumeIO.createTemp(in: targetFD, extensionName: (name as NSString).pathExtension)
            tempFD = created.fd
            tempName = created.name
            copied = 0
            sourceHash = SHA256()
            digest = ""
            journal.entries[name] = ResumeEntry(state: .partial, size: file.size, tempName: created.name,
                                                tempDevice: created.device, tempInode: created.inode,
                                                transferredBytes: 0, digest: "")
            do {
                try ResumeStore.save(journal, in: targetFD)
            } catch {
                close(tempFD)
                tempFD = -1
                ResumeStore.removeOwnedTemp(name: created.name, device: created.device, inode: created.inode, in: targetFD)
                journal.entries[name] = nil
                throw error
            }
        }

        if var current = journal.entries[name], current.transferredBytes != copied || current.digest != digest {
            current.transferredBytes = copied
            current.digest = digest
            journal.entries[name] = current
            try ResumeStore.save(journal, in: targetFD)
        }

        func update(_ work: Int64) {
            progress(ArchiveProgress(stage: .copying, currentFile: name, completedFiles: completedFiles,
                                     totalFiles: totalFiles, completedBytes: completedWork + (work - startCopied),
                                     totalBytes: totalWork, copiedFiles: copiedFiles))
        }
        update(copied)
        var lastCheckpoint = copied
        if copied < file.size {
            do {
                while copied < file.size {
                    try Task.checkCancellation()
                    let amount = Int(min(Int64(chunkSize), file.size - copied))
                    let data = try await read(file, copied, amount)
                    try Task.checkCancellation()
                    guard !data.isEmpty else {
                        throw ArchiveError.invalid("iPhone 返回的素材数据不完整：\(name)，请重新扫描后重试。")
                    }
                    guard data.count <= amount else {
                        throw ArchiveError.invalid("iPhone 返回的素材大小发生变化：\(name)。")
                    }
                    try confirmTarget(request.folderName, parent: destinationFD, target: targetFD)
                    let written = try writeAll(tempFD, data: data, name: name)
                    guard written == data.count else {
                        throw ArchiveError.invalid("写入不完整，请重新扫描：\(name)")
                    }
                    sourceHash.update(data: data)
                    copied += Int64(data.count)
                    if copied - lastCheckpoint >= checkpointBytes || copied == file.size {
                        guard let current = journal.entries[name] else { break }
                        var updated = current
                        updated.transferredBytes = copied
                        updated.digest = digestSnapshot(sourceHash)
                        journal.entries[name] = updated
                        digest = updated.digest
                        try ResumeStore.save(journal, in: targetFD)
                        lastCheckpoint = copied
                    }
                    update(copied)
                }
            } catch {
                if let current = journal.entries[name] {
                    var updated = current
                    updated.transferredBytes = copied
                    updated.digest = copied == 0 ? "" : digestSnapshot(sourceHash)
                    journal.entries[name] = updated
                    try? ResumeStore.save(journal, in: targetFD)
                }
                throw error
            }
        }
        try Task.checkCancellation()
        guard copied == file.size else { throw ArchiveError.invalid("复制未完整完成：\(name)") }
        let finalDigest = digestSnapshot(sourceHash)
        if let current = journal.entries[name] {
            var updated = current
            updated.transferredBytes = file.size
            updated.digest = finalDigest
            journal.entries[name] = updated
            try ResumeStore.save(journal, in: targetFD)
        }
        guard fsync(tempFD) == 0 else { throw PathPolicy.systemError("保存文件失败：\(name)") }
        let snapshot = try PathPolicy.snapshot(tempFD, name: name)
        guard snapshot.size == file.size else { throw ArchiveError.invalid("临时文件大小不正确：\(name)") }
        if var current = journal.entries[name] {
            current.state = .staged
            current.transferredBytes = file.size
            current.digest = finalDigest
            current.tempName = tempName
            journal.entries[name] = current
            try ResumeStore.save(journal, in: targetFD)
        }
        _ = tempName
    }

    private static func writeAll(_ fd: Int32, data: Data, name: String) throws -> Int {
        var offset = 0
        try data.withUnsafeBytes { raw in
            while offset < raw.count {
                let written = Darwin.write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else { throw PathPolicy.systemError("写入失败：\(name)") }
                offset += written
            }
        }
        return offset
    }

    private static func openStagedTemp(in targetFD: Int32, name: String, device: Int64, inode: UInt64, file: DeviceMediaItem) throws -> Int32 {
        guard let fd = try ResumeStore.openOwnedTemp(in: targetFD, name: name, device: device, inode: inode) else {
            throw ArchiveError.invalid("断点临时文件缺失，请重新开始归档：\(file.name)")
        }
        return fd
    }

    private static func verifyStaged(
        _ entry: StagedFile, digest: String, request: DeviceArchiveRequest,
        destinationFD: Int32, targetFD: Int32,
        completedFiles: Int, totalFiles: Int, completedWork: Int64, totalWork: Int64,
        progress: @escaping @Sendable (ArchiveProgress) -> Void
    ) throws {
        let file = entry.file
        guard lseek(entry.fd, 0, SEEK_SET) == 0 else { throw PathPolicy.systemError("无法读取待校验文件：\(file.name)") }
        try confirmStaged([entry], request: request, destinationFD: destinationFD, targetFD: targetFD)
        func update(_ work: Int64) {
            progress(ArchiveProgress(stage: .verifying, currentFile: file.name, completedFiles: completedFiles,
                                     totalFiles: totalFiles, completedBytes: completedWork + work,
                                     totalBytes: totalWork, copiedFiles: totalFiles))
        }
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        var targetHash = SHA256()
        var verified: Int64 = 0
        update(0)
        while true {
            try Task.checkCancellation()
            let count = buffer.withUnsafeMutableBytes { Darwin.read(entry.fd, $0.baseAddress!, $0.count) }
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw PathPolicy.systemError("无法读取目标校验数据：\(file.name)") }
            if count == 0 { break }
            guard verified <= file.size, Int64(count) <= file.size - verified else {
                throw ArchiveError.invalid("目标文件在校验时发生变化：\(file.name)")
            }
            targetHash.update(data: Data(buffer[0..<count]))
            verified += Int64(count)
            update(verified)
        }
        let copy = targetHash
        guard verified == file.size, ResumeStore.hex(copy.finalize()) == digest else {
            throw StagedCorruption()
        }
        try Task.checkCancellation()
        try confirmStaged([entry], request: request, destinationFD: destinationFD, targetFD: targetFD)
    }

    /// The hook is internal and exists for deterministic filesystem fault tests.
    /// Production always uses the default and the actual exclusive renames.
    static func commitStaged(_ staged: [StagedFile], request: DeviceArchiveRequest, parentFD: Int32, targetFD: Int32,
                             afterRename: (Int) throws -> Void = { _ in }) throws {
        var renamed: [StagedFile] = []
        var complete = false
        defer {
            if !complete {
                for entry in renamed { removeOwned(entry, name: entry.file.name, targetFD: targetFD) }
            }
        }
        for entry in staged { try requireAbsent(entry.file.name, in: targetFD) }
        // Two renames are not atomic; roll back only the inodes we created if
        // the second rename, cancellation, or a final identity check fails.
        for entry in staged {
            try Task.checkCancellation()
            try PathPolicy.confirmDirectory(request.destination, fd: parentFD)
            try confirmTarget(request.folderName, parent: parentFD, target: targetFD)
            try confirmFile(entry, name: entry.temporaryName, targetFD: targetFD)
            guard renameatx_np(targetFD, entry.temporaryName, targetFD, entry.file.name, UInt32(RENAME_EXCL)) == 0 else {
                throw PathPolicy.systemError("无法完成归档（目标可能已存在）：\(entry.file.name)")
            }
            renamed.append(entry)
            try afterRename(renamed.count)
        }
        try Task.checkCancellation()
        try PathPolicy.confirmDirectory(request.destination, fd: parentFD)
        try confirmTarget(request.folderName, parent: parentFD, target: targetFD)
        for entry in staged { try confirmFile(entry, name: entry.file.name, targetFD: targetFD) }
        complete = true
    }

    private static func archiveGroups(_ files: [DeviceMediaItem], mode: LivePhotoImportMode) throws -> [[DeviceMediaItem]] {
        let byID = Dictionary(uniqueKeysWithValues: files.map { ($0.id, $0) })
        let allIDs = Set(byID.keys)
        if mode == .stillOnly {
            guard files.allSatisfy({ DeviceMediaPlanner.hasValidComposition([$0], mode: mode, allIDs: allIDs) }) else {
                throw ArchiveError.invalid("仅静态照片归档清单包含无效关联或配套视频，请重新扫描。")
            }
            return files.map { [$0] }
        }
        var links: [String: Set<String>] = [:]
        for file in files {
            for companion in file.companionIDs {
                guard companion != file.id, byID[companion] != nil else {
                    throw ArchiveError.invalid("实况素材关联标识无效，请重新扫描。")
                }
                links[file.id, default: []].insert(companion)
                links[companion, default: []].insert(file.id)
            }
        }
        var visited = Set<String>()
        var result: [[DeviceMediaItem]] = []
        for file in files where !visited.contains(file.id) {
            var pending = [file.id], ids = Set<String>()
            while let id = pending.popLast() {
                guard ids.insert(id).inserted else { continue }
                pending.append(contentsOf: links[id, default: []])
            }
            let group = ids.compactMap { byID[$0] }.sorted { ($0.captureDay!, $0.name, $0.id) < ($1.captureDay!, $1.name, $1.id) }
            guard DeviceMediaPlanner.hasValidComposition(group, mode: mode, allIDs: allIDs) else {
                throw ArchiveError.invalid("关联素材的组成暂不支持，无法安全验证完整实况照片。")
            }
            result.append(group)
            visited.formUnion(ids)
        }
        return result
    }

    private static func removeOwned(_ entry: StagedFile, name: String, targetFD: Int32) {
        removeOwned(name: name, snapshot: entry.snapshot, targetFD: targetFD)
    }

    private static func removeOwned(name: String, snapshot: FileSnapshot, targetFD: Int32) {
        var current = stat()
        if fstatat(targetFD, name, &current, AT_SYMLINK_NOFOLLOW) == 0,
           (current.st_mode & S_IFMT) == S_IFREG,
           Int64(current.st_dev) == snapshot.device, UInt64(current.st_ino) == snapshot.inode {
            _ = unlinkat(targetFD, name, 0)
        }
    }

    private static func confirmFile(_ entry: StagedFile, name: String, targetFD: Int32) throws {
        let current = try PathPolicy.snapshot(entry.fd, name: entry.file.name)
        var named = stat()
        guard current == entry.snapshot, current.size == entry.file.size,
              fstatat(targetFD, name, &named, AT_SYMLINK_NOFOLLOW) == 0,
              (named.st_mode & S_IFMT) == S_IFREG, FileSnapshot(stat: named) == current else {
            throw ArchiveError.invalid("目标临时文件在归档期间发生变化：\(entry.file.name)")
        }
    }

    private static func confirmStaged(_ staged: [StagedFile], request: DeviceArchiveRequest, destinationFD: Int32, targetFD: Int32) throws {
        try PathPolicy.confirmDirectory(request.destination, fd: destinationFD)
        try confirmTarget(request.folderName, parent: destinationFD, target: targetFD)
        for entry in staged { try confirmFile(entry, name: entry.temporaryName, targetFD: targetFD) }
    }

    private static func requireAbsent(_ name: String, in directory: Int32) throws {
        var info = stat()
        if fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 {
            throw ArchiveError.invalid("旅行文件夹已存在，请修改旅行名称或保存位置。")
        }
        guard errno == ENOENT else { throw PathPolicy.systemError("无法检查旅行文件夹") }
    }

    private static func confirmTarget(_ name: String, parent: Int32, target: Int32) throws {
        var info = stat()
        let identity = try PathPolicy.directoryIdentity(target)
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
              Int64(info.st_dev) == identity.device, UInt64(info.st_ino) == identity.inode else {
            throw ArchiveError.invalid("旅行文件夹在归档期间发生变化，已停止复制。")
        }
    }
}
