import Foundation
import Testing
@testable import TravelArchiveCore

struct ResumeTests {
    private let day = CaptureDay("2026-08-26")!

    private final class FolderFixture: @unchecked Sendable {
        let root: URL
        let source: URL
        let destination: URL
        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("ResumeTests-folder-\(UUID().uuidString)", isDirectory: true)
            source = root.appendingPathComponent("source", isDirectory: true)
            destination = root.appendingPathComponent("destination", isDirectory: true)
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: root) }
        var request: ArchiveRequest {
            ArchiveRequest(name: "断点续传", start: CaptureDay("2026-08-26")!, end: CaptureDay("2026-08-28")!,
                           source: source, destination: destination)
        }
    }

    private func folderMedia(_ url: URL, kind: MediaKind, data: Data) throws -> MediaFile {
        try data.write(to: url)
        return MediaFile(url: url, kind: kind, captureDay: day, dateBasis: "fixture", snapshot: try FileSnapshot.read(url))
    }

    private func folderReport(_ request: ArchiveRequest, _ files: [MediaFile]) -> ScanReport {
        ScanReport(request: request, files: files, issues: [], outsideRangeCount: 0, ignoredCount: 0)
    }

    private func cancelSecondFile(folder: FolderFixture, first: MediaFile, second: MediaFile, scan: ScanReport) async throws -> ArchiveFailure {
        let task = Task.detached {
            try await ArchiveEngine.archive(report: scan) { progress in
                if progress.currentFile == "second.MP4", progress.stage == .copying, progress.completedBytes > first.size * 2 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
        }
        do {
            _ = try await task.value
            Issue.record("expected cancellation during second file")
            throw ArchiveError.invalid("missing cancellation")
        } catch let failure as ArchiveFailure {
            return failure
        }
    }

    @Test func folderArchiveResumesFromRetainedPartialAfterCancellation() async throws {
        let f = try FolderFixture()
        let firstData = Data(repeating: 1, count: 2_000_000)
        let secondData = Data(repeating: 2, count: 3_100_000)
        let first = try folderMedia(f.source.appendingPathComponent("first.MP4"), kind: .video, data: firstData)
        let second = try folderMedia(f.source.appendingPathComponent("second.MP4"), kind: .video, data: secondData)
        let scan = folderReport(f.request, [first, second])
        let failure = try await cancelSecondFile(folder: f, first: first, second: second, scan: scan)
        #expect(failure.completedFiles == 1 && failure.targetURL == f.request.targetURL)
        #expect(try resumeVisibleNames(in: f.request.targetURL) == ["first.MP4"])
        let hidden = try resumeHiddenNames(in: f.request.targetURL)
        #expect(hidden.contains { $0.hasSuffix(".json") })
        #expect(hidden.contains { $0.contains(".partial") })
        let status = try #require(ArchiveEngine.resumeStatus(for: scan))
        #expect(status.completedFiles == 1 && status.totalFiles == 2)
        #expect(status.retainedBytes > first.size && status.retainedBytes < scan.totalBytes)
        try ArchiveEngine.validateDestination(for: f.request, requiredBytes: scan.totalBytes)
        let result = try await ArchiveEngine.archive(report: scan)
        #expect(result.fileCount == 2)
        #expect(try Data(contentsOf: f.request.targetURL.appendingPathComponent("first.MP4")) == firstData)
        #expect(try Data(contentsOf: f.request.targetURL.appendingPathComponent("second.MP4")) == secondData)
        #expect(try resumeHiddenNames(in: f.request.targetURL).isEmpty)
        #expect(ArchiveEngine.resumeStatus(for: scan) == nil)
    }

    @Test func corruptedPartialBytesAreDetectedAndRecopied() async throws {
        let f = try FolderFixture()
        let secondData = Data(repeating: 2, count: 3_100_000)
        let first = try folderMedia(f.source.appendingPathComponent("first.MP4"), kind: .video, data: Data(repeating: 1, count: 2_000_000))
        let second = try folderMedia(f.source.appendingPathComponent("second.MP4"), kind: .video, data: secondData)
        let scan = folderReport(f.request, [first, second])
        _ = try await cancelSecondFile(folder: f, first: first, second: second, scan: scan)
        let temp = try #require(try resumeTempFiles(in: f.request.targetURL).first)
        let handle = try FileHandle(forWritingTo: temp)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Data([0xFF]))
        try handle.close()
        let result = try await ArchiveEngine.archive(report: scan)
        #expect(result.fileCount == 2)
        #expect(try Data(contentsOf: f.request.targetURL.appendingPathComponent("second.MP4")) == secondData)
        #expect(try resumeHiddenNames(in: f.request.targetURL).isEmpty)
    }

    @Test func discardResumeRemovesOnlyRetainedArtifacts() async throws {
        let f = try FolderFixture()
        let first = try folderMedia(f.source.appendingPathComponent("first.MP4"), kind: .video, data: Data(repeating: 1, count: 2_000_000))
        let second = try folderMedia(f.source.appendingPathComponent("second.MP4"), kind: .video, data: Data(repeating: 2, count: 3_100_000))
        let scan = folderReport(f.request, [first, second])
        _ = try await cancelSecondFile(folder: f, first: first, second: second, scan: scan)
        try ArchiveEngine.discardResume(for: f.request)
        #expect(try resumeVisibleNames(in: f.request.targetURL) == ["first.MP4"])
        #expect(try resumeHiddenNames(in: f.request.targetURL).isEmpty)
        #expect(ArchiveEngine.resumeStatus(for: scan) == nil)
        #expect(throws: (any Error).self) {
            try ArchiveEngine.validateDestination(for: f.request, requiredBytes: scan.totalBytes)
        }
    }

    @Test func differentSelectionCannotSilentlyDropJournalEntries() async throws {
        let f = try FolderFixture()
        let first = try folderMedia(f.source.appendingPathComponent("first.MP4"), kind: .video, data: Data(repeating: 1, count: 2_000_000))
        let second = try folderMedia(f.source.appendingPathComponent("second.MP4"), kind: .video, data: Data(repeating: 2, count: 3_100_000))
        let scan = folderReport(f.request, [first, second])
        _ = try await cancelSecondFile(folder: f, first: first, second: second, scan: scan)
        let different = folderReport(f.request, [first])
        do {
            _ = try await ArchiveEngine.archive(report: different)
            Issue.record("expected plan mismatch to be rejected")
        } catch let failure as ArchiveFailure {
            #expect(failure.message.contains("不一致"))
        }
        #expect(try resumeVisibleNames(in: f.request.targetURL) == ["first.MP4"])
        #expect(try resumeHiddenNames(in: f.request.targetURL).count >= 2)
    }

    @Test func differentRequestEndDateCannotReuseJournal() async throws {
        let f = try FolderFixture()
        let first = try folderMedia(f.source.appendingPathComponent("first.MP4"), kind: .video, data: Data(repeating: 1, count: 2_000_000))
        let second = try folderMedia(f.source.appendingPathComponent("second.MP4"), kind: .video, data: Data(repeating: 2, count: 3_100_000))
        let scan = folderReport(f.request, [first, second])
        _ = try await cancelSecondFile(folder: f, first: first, second: second, scan: scan)
        let other = ArchiveRequest(name: "断点续传", start: CaptureDay("2026-08-26")!, end: CaptureDay("2026-08-27")!,
                                   source: f.source, destination: f.destination)
        #expect(throws: (any Error).self) {
            try ArchiveEngine.validateDestination(for: other, requiredBytes: scan.totalBytes)
        }
    }

    // MARK: - Device imports

    private final class DeviceFixture: @unchecked Sendable {
        let root: URL
        init() throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("ResumeTests-device-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        }
        deinit { try? FileManager.default.removeItem(at: root) }
        var request: DeviceArchiveRequest {
            DeviceArchiveRequest(name: "手机断点", start: CaptureDay("2026-08-26")!, end: CaptureDay("2026-08-28")!,
                                 destination: root, timeZoneIdentifier: "Asia/Shanghai")
        }
    }

    private func deviceItem(_ id: String, _ name: String, kind: MediaKind, size: Int64) -> DeviceMediaItem {
        DeviceMediaItem(id: id, name: name, kind: kind, size: size, captureDay: day, dateBasis: "fixture")
    }

    private final class ReadLog: @unchecked Sendable {
        struct Call: Equatable { let name: String; let offset: Int64; let count: Int }
        private let lock = NSLock()
        private var calls: [Call] = []
        func append(_ name: String, _ offset: Int64, _ count: Int) {
            lock.lock(); defer { lock.unlock() }
            calls.append(Call(name: name, offset: offset, count: count))
        }
        func snapshot() -> [Call] { lock.lock(); defer { lock.unlock() }; return calls }
    }

    @Test func deviceArchiveResumesPartialBytesAndSkipsStagedFiles() async throws {
        let f = try DeviceFixture()
        let bigSize: Int64 = 2_500_000
        let data: [String: Data] = [
            "a.JPG": Data(repeating: 0x0A, count: 5),
            "big.MOV": Data(repeating: 0x0B, count: Int(bigSize)),
            "z.JPG": Data(repeating: 0x0C, count: 5)
        ]
        let firstItems = [deviceItem("a", "a.JPG", kind: .photo, size: 5),
                          deviceItem("big", "big.MOV", kind: .video, size: bigSize),
                          deviceItem("z", "z.JPG", kind: .photo, size: 5)]
        let firstReport = try DeviceMediaPlanner.scan(items: firstItems, request: f.request, deviceID: "session-1", deviceName: "测试 iPhone")
        let reads = ReadLog()
        do {
            _ = try await DeviceArchiveEngine.archive(report: firstReport, read: { item, offset, count in
                reads.append(item.name, offset, count)
                if item.name == "big.MOV", offset >= 1_048_576 { throw ArchiveError.invalid("USB 连接中断") }
                return try Self.slice(data[item.name]!, offset: offset, count: count)
            }, validate: {})
            Issue.record("expected an interrupted read")
        } catch let failure as ArchiveFailure {
            #expect(failure.completedFiles == 0)
        }
        #expect(try resumeVisibleNames(in: f.request.targetURL).isEmpty)
        let status = try #require(DeviceArchiveEngine.resumeStatus(for: firstReport))
        #expect(status.completedFiles == 0 && status.totalFiles == 3)
        #expect(status.retainedBytes == 5 + 1_048_576)
        try DeviceArchiveEngine.validateDestination(for: f.request, requiredBytes: firstReport.totalBytes)

        let resumedItems = [deviceItem("a2", "a.JPG", kind: .photo, size: 5),
                            deviceItem("big2", "big.MOV", kind: .video, size: bigSize),
                            deviceItem("z2", "z.JPG", kind: .photo, size: 5)]
        let resumedReport = try DeviceMediaPlanner.scan(items: resumedItems, request: f.request, deviceID: "session-2", deviceName: "测试 iPhone")
        let resumeReads = ReadLog()
        let result = try await DeviceArchiveEngine.archive(report: resumedReport, read: { item, offset, count in
            resumeReads.append(item.name, offset, count)
            return try Self.slice(data[item.name]!, offset: offset, count: count)
        }, validate: {})
        #expect(result.fileCount == 3)
        let calls = resumeReads.snapshot()
        #expect(!calls.contains { $0.name == "a.JPG" })
        let bigCalls = calls.filter { $0.name == "big.MOV" }
        #expect(bigCalls.first?.offset == 1_048_576)
        #expect(calls.first { $0.name == "z.JPG" }?.offset == 0)
        #expect(try Data(contentsOf: f.request.targetURL.appendingPathComponent("a.JPG")) == data["a.JPG"])
        #expect(try Data(contentsOf: f.request.targetURL.appendingPathComponent("big.MOV")) == data["big.MOV"])
        #expect(try Data(contentsOf: f.request.targetURL.appendingPathComponent("z.JPG")) == data["z.JPG"])
        #expect(try resumeHiddenNames(in: f.request.targetURL).isEmpty)
    }

    @Test func deviceArchiveResumesVerificationWithoutReadingDeviceAgain() async throws {
        let f = try DeviceFixture()
        let data: [String: Data] = [
            "a.JPG": Data(repeating: 1, count: 5),
            "b.MOV": Data(repeating: 2, count: 5),
            "c.JPG": Data(repeating: 3, count: 5)
        ]
        let items = [deviceItem("a", "a.JPG", kind: .photo, size: 5),
                     deviceItem("b", "b.MOV", kind: .video, size: 5),
                     deviceItem("c", "c.JPG", kind: .photo, size: 5)]
        let report = try DeviceMediaPlanner.scan(items: items, request: f.request, deviceID: "session-cancel", deviceName: "测试 iPhone")
        let task = Task.detached {
            try await DeviceArchiveEngine.archive(report: report, read: { item, offset, count in
                try Self.slice(data[item.name]!, offset: offset, count: count)
            }, validate: {}, progress: { progress in
                if progress.stage == .verifying, progress.completedFiles == 1 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            })
        }
        do {
            _ = try await task.value
            Issue.record("expected cancellation during verification")
        } catch let failure as ArchiveFailure {
            #expect(failure.completedFiles == 1 && failure.message.contains("取消"))
        }
        #expect(try resumeVisibleNames(in: f.request.targetURL) == ["a.JPG"])
        let status = try #require(DeviceArchiveEngine.resumeStatus(for: report))
        #expect(status.completedFiles == 1 && status.totalFiles == 3)

        let resumedItems = [deviceItem("a2", "a.JPG", kind: .photo, size: 5),
                            deviceItem("b2", "b.MOV", kind: .video, size: 5),
                            deviceItem("c2", "c.JPG", kind: .photo, size: 5)]
        let resumedReport = try DeviceMediaPlanner.scan(items: resumedItems, request: f.request, deviceID: "session-resume", deviceName: "测试 iPhone")
        let reads = ReadLog()
        let result = try await DeviceArchiveEngine.archive(report: resumedReport, read: { item, offset, count in
            reads.append(item.name, offset, count)
            throw ArchiveError.invalid("已暂存文件不应再次读取设备")
        }, validate: {})
        #expect(result.fileCount == 3)
        #expect(reads.snapshot().isEmpty)
        for file in ["a.JPG", "b.MOV", "c.JPG"] {
            #expect(try Data(contentsOf: f.request.targetURL.appendingPathComponent(file)) == data[file])
        }
        #expect(try resumeHiddenNames(in: f.request.targetURL).isEmpty)
    }

    @Test func tamperedDevicePartialRestartsThatFileFromZero() async throws {
        let f = try DeviceFixture()
        let bigSize: Int64 = 2_500_000
        let data: [String: Data] = [
            "a.JPG": Data(repeating: 0x0A, count: 5),
            "big.MOV": Data(repeating: 0x0B, count: Int(bigSize)),
            "z.JPG": Data(repeating: 0x0C, count: 5)
        ]
        let firstItems = [deviceItem("a", "a.JPG", kind: .photo, size: 5),
                          deviceItem("big", "big.MOV", kind: .video, size: bigSize),
                          deviceItem("z", "z.JPG", kind: .photo, size: 5)]
        let firstReport = try DeviceMediaPlanner.scan(items: firstItems, request: f.request, deviceID: "session-tamper-1", deviceName: "测试 iPhone")
        do {
            _ = try await DeviceArchiveEngine.archive(report: firstReport, read: { item, offset, count in
                if item.name == "big.MOV", offset >= 1_048_576 { throw ArchiveError.invalid("USB 连接中断") }
                return try Self.slice(data[item.name]!, offset: offset, count: count)
            }, validate: {})
            Issue.record("expected an interrupted read")
        } catch is ArchiveFailure {}
        let partials = try resumeTempFiles(in: f.request.targetURL).sorted { ((try? FileSnapshot.read($0).size) ?? 0) > ((try? FileSnapshot.read($1).size) ?? 0) }
        let bigTemp = try #require(partials.first)
        #expect(try FileSnapshot.read(bigTemp).size == 1_048_576)
        let handle = try FileHandle(forWritingTo: bigTemp)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Data([0xFF]))
        try handle.close()

        let resumedItems = [deviceItem("a2", "a.JPG", kind: .photo, size: 5),
                            deviceItem("big2", "big.MOV", kind: .video, size: bigSize),
                            deviceItem("z2", "z.JPG", kind: .photo, size: 5)]
        let resumedReport = try DeviceMediaPlanner.scan(items: resumedItems, request: f.request, deviceID: "session-tamper-2", deviceName: "测试 iPhone")
        let reads = ReadLog()
        let result = try await DeviceArchiveEngine.archive(report: resumedReport, read: { item, offset, count in
            reads.append(item.name, offset, count)
            return try Self.slice(data[item.name]!, offset: offset, count: count)
        }, validate: {})
        #expect(result.fileCount == 3)
        #expect(reads.snapshot().first { $0.name == "big.MOV" }?.offset == 0)
        #expect(try Data(contentsOf: f.request.targetURL.appendingPathComponent("big.MOV")) == data["big.MOV"])
        #expect(try resumeHiddenNames(in: f.request.targetURL).isEmpty)
    }

    @Test func corruptedStagedTempIsDiscardedAndRecopiedOnNextRun() async throws {
        let f = try DeviceFixture()
        let data: [String: Data] = [
            "a.JPG": Data(repeating: 1, count: 5),
            "b.MOV": Data(repeating: 2, count: 5),
            "c.JPG": Data(repeating: 3, count: 5)
        ]
        let items = [deviceItem("a", "a.JPG", kind: .photo, size: 5),
                     deviceItem("b", "b.MOV", kind: .video, size: 5),
                     deviceItem("c", "c.JPG", kind: .photo, size: 5)]
        let report = try DeviceMediaPlanner.scan(items: items, request: f.request, deviceID: "session-stage-cancel", deviceName: "测试 iPhone")
        let task = Task.detached {
            try await DeviceArchiveEngine.archive(report: report, read: { item, offset, count in
                try Self.slice(data[item.name]!, offset: offset, count: count)
            }, validate: {}, progress: { progress in
                if progress.stage == .verifying, progress.completedFiles == 1 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            })
        }
        do { _ = try await task.value; Issue.record("expected cancellation") }
        catch is ArchiveFailure {}
        // Corrupt one remaining staged temporary file in place.
        let damaged = try #require(try resumeTempFiles(in: f.request.targetURL).first)
        let handle = try FileHandle(forWritingTo: damaged)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: Data([0xEE]))
        try handle.close()
        do {
            _ = try await DeviceArchiveEngine.archive(report: report, read: { item, offset, count in
                try Self.slice(data[item.name]!, offset: offset, count: count)
            }, validate: {})
            Issue.record("corrupted staged temp should be rejected once")
        } catch let failure as ArchiveFailure {
            #expect(failure.message.contains("暂存分片校验失败"))
        }
        let retryReads = ReadLog()
        let result = try await DeviceArchiveEngine.archive(report: report, read: { item, offset, count in
            retryReads.append(item.name, offset, count)
            return try Self.slice(data[item.name]!, offset: offset, count: count)
        }, validate: {})
        #expect(result.fileCount == 3)
        let recopied = retryReads.snapshot()
        #expect(recopied.count == 1 && recopied[0].offset == 0 && recopied[0].name != "a.JPG")
        #expect(["b.MOV", "c.JPG"].contains(recopied[0].name))
        for file in ["a.JPG", "b.MOV", "c.JPG"] {
            #expect(try Data(contentsOf: f.request.targetURL.appendingPathComponent(file)) == data[file])
        }
    }

    @Test func corruptJournalBlocksResumeAndCanBeDiscarded() async throws {
        let f = try DeviceFixture()
        let items = [deviceItem("a", "a.JPG", kind: .photo, size: 5),
                     deviceItem("big", "big.MOV", kind: .video, size: 2_500_000)]
        let report = try DeviceMediaPlanner.scan(items: items, request: f.request, deviceID: "session-corrupt", deviceName: "测试 iPhone")
        do {
            _ = try await DeviceArchiveEngine.archive(report: report, read: { item, offset, count in
                if item.name == "big.MOV", offset >= 1_048_576 { throw ArchiveError.invalid("USB 连接中断") }
                return Data(repeating: 1, count: count)
            }, validate: {})
            Issue.record("expected an interrupted read")
        } catch is ArchiveFailure {}
        let journal = f.request.targetURL.appendingPathComponent(".travelarchive-journal.json")
        #expect(FileManager.default.fileExists(atPath: journal.path))
        try Data("not a journal".utf8).write(to: journal)
        #expect(throws: (any Error).self) {
            try DeviceArchiveEngine.validateDestination(for: f.request, requiredBytes: report.totalBytes)
        }
        try DeviceArchiveEngine.discardResume(for: report)
        #expect(!FileManager.default.fileExists(atPath: f.request.targetURL.path))
    }

    private static func slice(_ data: Data, offset: Int64, count: Int) throws -> Data {
        guard offset >= 0, count > 0, offset + Int64(count) <= Int64(data.count) else {
            throw ArchiveError.invalid("fixture read out of range")
        }
        return data.subdata(in: Int(offset)..<(Int(offset) + count))
    }
}
