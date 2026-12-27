import Foundation
import Darwin
import CryptoKit

public enum ArchiveEngine {
    private static let bufferSize = 1_048_576
    /// Unclean-exit journal checkpoint interval. Cancellation and errors still
    /// flush the exact current byte offset in their catch handlers, so cancel
    /// resume keeps its exact position while normal copies avoid thousands of
    /// per-8MB fsync + atomic rename cycles on large video files.
    private static let checkpointBytes: Int64 = 256 * 1_048_576
    private static let spaceMargin: Int64 = 10 * 1_048_576

    /// Read-only preflight. This never creates a directory or a test file.
    /// An existing target folder is accepted only when it contains a valid
    /// resume journal for this exact request.
    public static func validateDestination(for request: ArchiveRequest, requiredBytes: Int64 = 0) throws {
        try request.validateBasics()
        guard requiredBytes >= 0, requiredBytes <= Int64.max - spaceMargin else {
            throw ArchiveError.invalid("素材大小无效或过大。")
        }
        let source = try PathPolicy.canonicalDirectory(request.source)
        let destination = try PathPolicy.canonicalDirectory(request.destination)
        let sourceFD = try PathPolicy.openDirectory(source)
        defer { close(sourceFD) }
        let destinationFD = try PathPolicy.openDirectory(destination)
        defer { close(destinationFD) }
        try validateLocations(request, source: source, destination: destination, sourceFD: sourceFD, destinationFD: destinationFD)
        _ = try ResumeTarget.inspect(folderName: request.folderName, kind: .folder, name: request.name,
                                     start: request.start, end: request.end, in: destinationFD)
        guard faccessat(destinationFD, ".", W_OK | X_OK, 0) == 0 else {
            throw ArchiveError.invalid("保存位置不可写，请选择其他文件夹。")
        }
        let values = try destination.resourceValues(forKeys: [.volumeIsReadOnlyKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        guard values.volumeIsReadOnly != true else { throw ArchiveError.invalid("保存位置是只读存储。") }
        // Prefer immediately available space. Important-usage capacity may also
        // include purgeable storage, so only use it when the ordinary value is absent.
        let available = values.volumeAvailableCapacity.map(Int64.init) ?? values.volumeAvailableCapacityForImportantUsage
        guard let available, available >= 0 else {
            throw ArchiveError.invalid("无法确认保存位置的可用空间，请重新连接存储或更换位置。")
        }
        guard available >= requiredBytes + spaceMargin else {
            throw ArchiveError.invalid("保存位置空间不足，需要容纳全部素材并保留至少 10 MB 余量。")
        }
    }

    /// Reports retained progress for an interrupted archive of `report`.
    public static func resumeStatus(for report: ScanReport) -> ArchiveResumeStatus? {
        let request = report.request
        guard let destination = try? PathPolicy.canonicalDirectory(request.destination),
              let destinationFD = try? PathPolicy.openDirectory(destination) else { return nil }
        defer { close(destinationFD) }
        let targetFD = openat(destinationFD, request.folderName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard targetFD >= 0 else { return nil }
        defer { close(targetFD) }
        guard let journal = try? ResumeStore.load(in: targetFD),
              journal.matches(kind: .folder, name: request.name, start: request.start, end: request.end) else { return nil }
        let items = report.files.map {
            DeviceMediaItem(id: $0.url.path, name: $0.url.lastPathComponent, kind: $0.kind, size: $0.size,
                            captureDay: $0.captureDay, dateBasis: $0.dateBasis)
        }
        guard journal.isCompatible(plan: items) else { return nil }
        let status = journal.status(plan: items)
        return status.hasProgress ? status : nil
    }

    /// Removes only journal-owned unfinished files and the journal itself.
    public static func discardResume(for request: ArchiveRequest) throws {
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

    /// Call from a background task. Interrupted or failed copies keep a hidden
    /// journal and partial files so a later run resumes from the last verified
    /// byte. Cancellation preserves verified files and resumable partial data.
    public static func archive(report: ScanReport, progress: @escaping @Sendable (ArchiveProgress) -> Void = { _ in }) async throws -> ArchiveResult {
        var completedFiles = 0
        var createdTarget: URL?
        var currentFile = ""
        do {
            try Task.checkCancellation()
            guard report.canArchive else { throw ArchiveError.invalid("没有可归档的素材，或扫描中仍有未解决的问题。") }
            let request = report.request
            let total = try validatedTotal(report.files)
            guard total <= Int64.max / 2 else { throw ArchiveError.invalid("素材大小超过单次归档限制。") }
            try validateDestination(for: request, requiredBytes: total)
            let source = try PathPolicy.canonicalDirectory(request.source)
            let destination = try PathPolicy.canonicalDirectory(request.destination)
            let sourceFD = try PathPolicy.openDirectory(source)
            defer { close(sourceFD) }
            let destinationFD = try PathPolicy.openDirectory(destination)
            defer { close(destinationFD) }
            try validateLocations(request, source: source, destination: destination, sourceFD: sourceFD, destinationFD: destinationFD)
            var names = Set<String>()
            var relativePaths: [[String]] = []
            for file in report.files {
                try Task.checkCancellation()
                currentFile = file.url.lastPathComponent
                guard MediaFormats.kind(forFilename: currentFile) == file.kind else {
                    throw ArchiveError.invalid("不支持的素材类型：\(currentFile)；LRF、LRV、THM 等代理/辅助文件不参与归档。")
                }
                guard file.captureDay >= request.start, file.captureDay <= request.end else {
                    throw ArchiveError.invalid("素材日期不在旅行范围内：\(currentFile)")
                }
                let key = currentFile.precomposedStringWithCanonicalMapping.lowercased(with: Locale(identifier: "en_US_POSIX"))
                guard names.insert(key).inserted else { throw ArchiveError.invalid("存在重名素材：\(currentFile)，请调整素材来源。") }
                let relative = try PathPolicy.relativeComponents(file: file.url, source: request.source)
                let fd = try PathPolicy.openSource(relative, in: sourceFD)
                defer { close(fd) }
                try requireSnapshot(file.snapshot, fd: fd, name: currentFile)
                relativePaths.append(relative)
            }
            try PathPolicy.confirmDirectory(request.source, fd: sourceFD)
            try PathPolicy.confirmDirectory(request.destination, fd: destinationFD)
            try Task.checkCancellation()
            let targetState = try ResumeTarget.inspect(folderName: request.folderName, kind: .folder,
                                                       name: request.name, start: request.start, end: request.end,
                                                       in: destinationFD)
            let targetFD: Int32
            var journal: ArchiveResumeJournal
            switch targetState {
            case .absent:
                guard mkdirat(destinationFD, request.folderName, mode_t(0o700)) == 0 else {
                    if errno == EEXIST { throw ArchiveError.invalid("旅行文件夹已存在，请修改旅行名称或保存位置。") }
                    throw PathPolicy.systemError("无法创建旅行文件夹")
                }
                targetFD = openat(destinationFD, request.folderName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard targetFD >= 0 else { throw PathPolicy.systemError("无法打开新建的旅行文件夹") }
                journal = ArchiveResumeJournal(kind: .folder, name: request.name, start: request.start, end: request.end)
            case .resumable(let existing):
                targetFD = openat(destinationFD, request.folderName, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard targetFD >= 0 else { throw ArchiveError.invalid("旅行文件夹已存在，请修改旅行名称或保存位置。") }
                journal = existing
            }
            defer { close(targetFD) }
            createdTarget = request.targetURL
            try confirmTarget(request.folderName, parent: destinationFD, target: targetFD)
            try reconcilePlan(report.files, journal: &journal, targetFD: targetFD)
            try ResumeStore.save(journal, in: targetFD)

            var completedWork: Int64 = 0
            for file in report.files {
                guard let entry = journal.entries[file.url.lastPathComponent], entry.state == .committed else { continue }
                completedFiles += 1
                completedWork += file.size * 2
            }
            if completedFiles > 0 {
                progress(ArchiveProgress(stage: completedFiles < report.files.count ? .copying : .verifying,
                                         currentFile: "", completedFiles: completedFiles, totalFiles: report.files.count,
                                         completedBytes: completedWork, totalBytes: total * 2))
            }
            for (file, relative) in zip(report.files, relativePaths) {
                currentFile = file.url.lastPathComponent
                try Task.checkCancellation()
                try PathPolicy.confirmDirectory(request.source, fd: sourceFD)
                try PathPolicy.confirmDirectory(request.destination, fd: destinationFD)
                try confirmTarget(request.folderName, parent: destinationFD, target: targetFD)
                if let entry = journal.entries[currentFile], entry.state == .committed { continue }
                _ = try copyAndVerifyOne(
                    file, relative: relative, sourceFD: sourceFD, destinationFD: destinationFD, targetFD: targetFD,
                    journal: &journal, request: request,
                    completedFiles: completedFiles, totalFiles: report.files.count,
                    completedWork: completedWork, totalWork: total * 2, progress: progress)
                completedFiles += 1
                completedWork += file.size * 2
                progress(ArchiveProgress(stage: .verifying, currentFile: currentFile, completedFiles: completedFiles,
                                         totalFiles: report.files.count, completedBytes: completedWork, totalBytes: total * 2))
            }
            try PathPolicy.confirmDirectory(request.destination, fd: destinationFD)
            try confirmTarget(request.folderName, parent: destinationFD, target: targetFD)
            guard journal.entries.values.allSatisfy({ $0.state == .committed }) else {
                throw ArchiveError.invalid("归档清单尚未全部校验完成，请重新开始归档。")
            }
            ResumeStore.removeJournal(in: targetFD)
            return ArchiveResult(targetURL: request.targetURL, fileCount: completedFiles, totalBytes: total)
        } catch {
            let reason = error is CancellationError ? "归档已取消。" : error.localizedDescription
            let details = currentFile.isEmpty ? reason : "\(reason)\n涉及素材：\(currentFile)"
            throw ArchiveFailure(message: details, completedFiles: completedFiles, targetURL: createdTarget)
        }
    }

    /// Reconciles persisted entries with the current plan before copying.
    private static func reconcilePlan(_ files: [MediaFile], journal: inout ArchiveResumeJournal, targetFD: Int32) throws {
        let plan: [String: MediaFile] = Dictionary(uniqueKeysWithValues: files.map { ($0.url.lastPathComponent, $0) })
        for name in journal.entries.keys.sorted() {
            guard let entry = journal.entries[name] else { continue }
            guard let file = plan[name], entry.size == file.size, entry.state != .staged else {
                throw ArchiveError.invalid("断点记录与当前选择不一致：\(name)，请保持上次选择，或先放弃断点后重新开始。")
            }
            if entry.state == .committed {
                if let problem = verifyCommitted(name: name, file: file, entry: entry, targetFD: targetFD) {
                    if problem == .missing {
                        journal.entries[name] = nil
                    } else {
                        throw ArchiveError.invalid("断点记录与已归档文件不一致：\(name)，请核对后更换保存位置。")
                    }
                }
            } else if entryExists(name, targetFD: targetFD) {
                throw ArchiveError.invalid("旅行文件夹已存在同名素材：\(name)，不会覆盖已有文件。")
            }
        }
        for file in files {
            let name = file.url.lastPathComponent
            guard journal.entries[name] == nil else { continue }
            if entryExists(name, targetFD: targetFD) {
                throw ArchiveError.invalid("旅行文件夹已存在同名素材：\(name)，不会覆盖已有文件。")
            }
        }
    }

    private enum CommittedCheck {
        case missing
        case mismatch
    }

    private static func verifyCommitted(name: String, file: MediaFile, entry: ResumeEntry, targetFD: Int32) -> CommittedCheck? {
        let fd = openat(targetFD, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 { return errno == ENOENT ? .missing : .mismatch }
        defer { close(fd) }
        guard let snapshot = try? PathPolicy.snapshot(fd, name: name), snapshot.size == file.size,
              entry.digest.count == 64 else { return .mismatch }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress!, $0.count) }
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { return .mismatch }
            if count == 0 { break }
            hasher.update(data: Data(buffer[0..<count]))
        }
        let copy = hasher
        guard ResumeStore.hex(copy.finalize()) == entry.digest else { return .mismatch }
        return nil
    }

    private static func entryExists(_ name: String, targetFD: Int32) -> Bool {
        var info = stat()
        return fstatat(targetFD, name, &info, AT_SYMLINK_NOFOLLOW) == 0
    }

    private static func validatedTotal(_ files: [MediaFile]) throws -> Int64 {
        var total: Int64 = 0
        for file in files {
            guard file.size >= 0 else { throw ArchiveError.invalid("素材大小无效：\(file.url.lastPathComponent)") }
            let sum = total.addingReportingOverflow(file.size)
            guard !sum.overflow else { throw ArchiveError.invalid("素材总大小过大。") }
            total = sum.partialValue
        }
        return total
    }

    private static func validateLocations(_ request: ArchiveRequest, source: URL, destination: URL, sourceFD: Int32, destinationFD: Int32) throws {
        guard !PathPolicy.isWithin(destination, source), !PathPolicy.isWithin(destination.appendingPathComponent(request.folderName), source) else {
            throw ArchiveError.invalid("保存位置不能位于素材来源文件夹内，请选择相机存储之外的位置。")
        }
        let sourceID = try PathPolicy.directoryIdentity(sourceFD)
        let destinationID = try PathPolicy.directoryIdentity(destinationFD)
        let sourceVolume = try source.resourceValues(forKeys: [.volumeIsInternalKey, .volumeURLKey])
        if sourceID.device == destinationID.device {
            guard sourceVolume.volumeIsInternal == true else {
                throw ArchiveError.invalid("保存位置不能与相机或外置素材来源位于同一存储卷。")
            }
        }
        let destinationVolume = try destination.resourceValues(forKeys: [.volumeURLKey])
        if sourceVolume.volumeIsInternal != true,
           let sourceVolumeURL = sourceVolume.volume,
           let destinationVolumeURL = destinationVolume.volume,
           sourceVolumeURL.standardizedFileURL == destinationVolumeURL.standardizedFileURL {
            throw ArchiveError.invalid("保存位置不能与相机或外置素材来源位于同一存储卷。")
        }
    }

    private static func requireSnapshot(_ expected: FileSnapshot, fd: Int32, name: String) throws {
        guard try PathPolicy.snapshot(fd, name: name) == expected else {
            throw ArchiveError.invalid("素材在扫描后发生变化，请重新扫描：\(name)")
        }
    }

    private static func confirmTarget(_ name: String, parent: Int32, target: Int32) throws {
        var info = stat()
        let identity = try PathPolicy.directoryIdentity(target)
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
              (info.st_mode & S_IFMT) == S_IFDIR,
              Int64(info.st_dev) == identity.device, UInt64(info.st_ino) == identity.inode else {
            throw ArchiveError.invalid("旅行文件夹在归档期间发生变化，已停止复制。")
        }
    }

    private static func digestSnapshot(_ hasher: SHA256) -> String {
        let copy = hasher
        return ResumeStore.hex(copy.finalize())
    }

    private static func hashZeroCopy(_ hasher: inout SHA256, buffer: inout [UInt8], count: Int) {
        buffer.withUnsafeBytes { raw in
            let view = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: raw.baseAddress!), count: count, deallocator: .none)
            hasher.update(data: view)
        }
    }

    private static func copyAndVerifyOne(
        _ file: MediaFile, relative: [String], sourceFD: Int32, destinationFD: Int32, targetFD: Int32,
        journal: inout ArchiveResumeJournal, request: ArchiveRequest,
        completedFiles: Int, totalFiles: Int, completedWork: Int64, totalWork: Int64,
        progress: @escaping @Sendable (ArchiveProgress) -> Void
    ) throws -> String {
        let name = file.url.lastPathComponent
        let source = try PathPolicy.openSource(relative, in: sourceFD)
        defer { close(source) }
        try requireSnapshot(file.snapshot, fd: source, name: name)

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
            // The recorded temporary path disappeared: restart this file safely.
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

        func update(_ stage: ArchiveProgress.Stage, work: Int64) {
            progress(ArchiveProgress(stage: stage, currentFile: name, completedFiles: completedFiles, totalFiles: totalFiles,
                                     completedBytes: completedWork + work, totalBytes: totalWork))
        }

        update(.copying, work: copied)
        var lastCheckpoint = copied
        if copied < file.size {
            guard lseek(source, off_t(copied), SEEK_SET) == off_t(copied) else {
                throw PathPolicy.systemError("无法定位素材续传位置：\(name)")
            }
            var buffer = [UInt8](repeating: 0, count: bufferSize)
            do {
                while copied < file.size {
                    try Task.checkCancellation()
                    let remaining = file.size - copied
                    let count = try readChunk(source, buffer: &buffer, limit: Int(min(Int64(buffer.count), remaining)), name: name)
                    if count == 0 { throw ArchiveError.invalid("素材在复制时变短，请重新扫描：\(name)") }
                    guard Int64(count) <= remaining else {
                        throw ArchiveError.invalid("素材在复制时变大，请重新扫描：\(name)")
                    }
                    try writeAll(tempFD, buffer: buffer, count: count, name: name)
                    hashZeroCopy(&sourceHash, buffer: &buffer, count: count)
                    copied += Int64(count)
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
                    update(.copying, work: copied)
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
        guard copied == file.size else { throw ArchiveError.invalid("复制未完整完成：\(name)") }
        let finalDigest = digestSnapshot(sourceHash)
        if var current = journal.entries[name] {
            current.transferredBytes = file.size
            current.digest = finalDigest
            journal.entries[name] = current
            try ResumeStore.save(journal, in: targetFD)
        }
        digest = finalDigest
        try requireSnapshot(file.snapshot, fd: source, name: name)
        guard fsync(tempFD) == 0 else { throw PathPolicy.systemError("保存文件失败：\(name)") }
        let copiedSnapshot = try PathPolicy.snapshot(tempFD, name: name)
        guard copiedSnapshot.size == file.size else {
            throw ArchiveError.invalid("目标临时文件大小不正确：\(name)")
        }

        guard lseek(tempFD, 0, SEEK_SET) == 0 else { throw PathPolicy.systemError("无法开始校验：\(name)") }
        var targetHash = SHA256()
        var verified: Int64 = 0
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        update(.verifying, work: copied)
        while true {
            try Task.checkCancellation()
            let count = buffer.withUnsafeMutableBytes { Darwin.read(tempFD, $0.baseAddress!, $0.count) }
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw PathPolicy.systemError("无法读取待校验文件：\(name)") }
            if count == 0 { break }
            guard verified <= file.size, Int64(count) <= file.size - verified else {
                throw ArchiveError.invalid("目标文件在校验时发生变化：\(name)")
            }
            hashZeroCopy(&targetHash, buffer: &buffer, count: count)
            verified += Int64(count)
            update(.verifying, work: copied + verified)
        }
        let verifiedHash = targetHash
        guard verified == file.size, ResumeStore.hex(verifiedHash.finalize()) == digest else {
            throw ArchiveError.invalid("复制结果校验失败：\(name)，未将残缺文件计为成功。")
        }
        try requireSnapshot(file.snapshot, fd: source, name: name)
        // Also verify the pathname, so replacing/unlinking a source while its old
        // descriptor remains valid cannot produce a misleading success result.
        let finalSource = try PathPolicy.openSource(relative, in: sourceFD)
        defer { close(finalSource) }
        try requireSnapshot(file.snapshot, fd: finalSource, name: name)
        let outputSnapshot = try PathPolicy.snapshot(tempFD, name: name)
        var temporaryStat = stat()
        guard outputSnapshot == copiedSnapshot, outputSnapshot.size == file.size,
              fstatat(targetFD, tempName, &temporaryStat, AT_SYMLINK_NOFOLLOW) == 0,
              (temporaryStat.st_mode & S_IFMT) == S_IFREG,
              FileSnapshot(stat: temporaryStat) == outputSnapshot else {
            throw ArchiveError.invalid("目标临时文件在归档期间发生变化：\(name)")
        }
        try PathPolicy.confirmDirectory(request.destination, fd: destinationFD)
        try confirmTarget(request.folderName, parent: destinationFD, target: targetFD)
        try Task.checkCancellation()
        guard renameatx_np(targetFD, tempName, targetFD, name, UInt32(RENAME_EXCL)) == 0 else {
            throw PathPolicy.systemError("无法完成归档（目标可能已存在）：\(name)")
        }
        if var committed = journal.entries[name] {
            committed.state = .committed
            committed.tempName = nil
            committed.tempDevice = nil
            committed.tempInode = nil
            committed.transferredBytes = file.size
            committed.digest = digest
            journal.entries[name] = committed
        }
        try? ResumeStore.save(journal, in: targetFD)
        return digest
    }

    private static func writeAll(_ fd: Int32, buffer: [UInt8], count: Int, name: String) throws {
        var offset = 0
        try buffer.withUnsafeBytes { raw in
            while offset < count {
                let written = Darwin.write(fd, raw.baseAddress!.advanced(by: offset), count - offset)
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else { throw PathPolicy.systemError("写入失败：\(name)") }
                offset += written
            }
        }
    }

    private static func readChunk(_ fd: Int32, buffer: inout [UInt8], limit: Int, name: String) throws -> Int {
        precondition(limit <= buffer.count)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress!, limit) }
            if count < 0 && errno == EINTR { continue }
            guard count >= 0 else { throw PathPolicy.systemError("读取失败：\(name)") }
            return count
        }
    }
}
