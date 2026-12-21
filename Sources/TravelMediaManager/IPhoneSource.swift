import Combine
import Foundation
import OSLog
@preconcurrency import ImageCaptureCore
import TravelArchiveCore

struct ConnectedPhone: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
}

/// A user-started, USB-only ImageCaptureCore session. The catalog and its file
/// objects remain alive until import ends; they never survive a reconnection.
@MainActor
final class IPhoneSource: NSObject, ObservableObject {
    @Published private(set) var devices: [ConnectedPhone] = []
    @Published var selectedDeviceID: String? {
        didSet {
            guard selectedDeviceID != oldValue else { return }
            invalidate("设备选择已改变，请重新扫描。")
            if camera == nil { isReady = selectedDeviceID.flatMap { cameras[$0] } != nil && !requiresRestart }
        }
    }
    @Published private(set) var statusMessage = "请用数据线连接 iPhone，解锁并信任此 Mac，然后查找设备。"
    @Published private(set) var isReady = false
    @Published private(set) var isDiscovering = false
    @Published private(set) var catalogRevision = 0
    @Published private(set) var locationGroups: [DevicePlaceGroup] = []
    private(set) var lastPlaceResolution: PlaceResolutionResult?

    private var browser: ICDeviceBrowser?
    private var cameras: [String: ICCameraDevice] = [:]
    private var camera: ICCameraDevice?
    private var discovery: Task<Void, Never>?
    private var discoveryDeadline: Timer?
    private var scanContext: CameraScanContext?
    private var closeDeadline: Timer?
    private var closeRequestID: UUID?
    private var generation = 0
    private var catalogFrozen = false
    private var catalogOpenState = CameraCatalogOpenState()
    private var catalogPhase = 0
    private static let stateLogger = Logger(subsystem: "io.github.waton1990.travel-media-manager", category: "PublicUSBState")
    private var closingSession = false
    private var requiresRestart = false
    private var closeWaiters: [CheckedContinuation<Void, Never>] = []
    private var catalogCompletion: ((Result<Void, Error>) -> Void)?
    private var pendingID: UUID?
    private var pendingFailure: ((Error) -> Void)?
    private var requestDeadline: Timer?
    private var metadataFile: ICCameraFile?
    private var scannedToken: String?
    private var scannedItems: [String: DeviceMediaItem] = [:]
    private var fileRecords: [String: CameraFileRecord] = [:]
    private var preparedIDs = Set<String>()
    private var preparedCheckIDs = Set<String>()
    /// Coordinates are matched locally by the bundled offline city index first.
    /// Network geocoding is opt-in and only runs when the offline index misses.
    @Published var allowsNetworkGeocoding = false
    private let placeResolver = PlaceNameResolver(offlineLookup: { coordinate in OfflineCityIndex.lookup(coordinate) })

    func start() {
        guard !isDiscovering else { return }
        guard !requiresRestart else {
            statusMessage = "设备未确认关闭上次会话。请退出并重新打开应用，再连接手机。"
            return
        }
        invalidate("正在关闭上次手机读取连接…")
        let discoveryEpoch = generation
        isDiscovering = true
        discovery = Task { [weak self] in
            guard let self else { return }
            await closeCurrentSession()
            guard generation == discoveryEpoch else {
                if !Task.isCancelled { isDiscovering = false }
                return
            }
            guard !Task.isCancelled, !requiresRestart else { isDiscovering = false; return }
            browser?.stop(); browser?.delegate = nil
            cameras = [:]; devices = []; selectedDeviceID = nil
            let next = ICDeviceBrowser()
            browser = next
            next.delegate = self
            next.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue)!
            statusMessage = "正在查找通过数据线连接的 iPhone…"
            discoveryDeadline?.invalidate()
            discoveryDeadline = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.browser === next else { return }
                    self.finishDiscovery()
                }
            }
            next.start()
            trace(.browserStarted)
        }
    }

    func stop() {
        discovery?.cancel(); discovery = nil
        discoveryDeadline?.invalidate(); discoveryDeadline = nil
        browser?.stop(); browser?.delegate = nil; browser = nil
        isDiscovering = false; cameras = [:]; devices = []
        if selectedDeviceID != nil { selectedDeviceID = nil }
        else { invalidate("已关闭手机读取连接。") }
        statusMessage = "已关闭手机读取连接。"
    }

    func cancelPendingReads() {
        trace(.cancelRequested, device: camera)
        invalidate("已停止手机读取。请重新扫描后再归档。", error: CancellationError())
        if camera == nil { isReady = !requiresRestart && selectedDeviceID.flatMap({ cameras[$0] }) != nil }
    }

    func scan(request: DeviceArchiveRequest,
              progress: @escaping @Sendable (ScanProgress) -> Void) async throws -> DeviceScanReport {
        try request.validateBasics()
        guard scanContext == nil, pendingID == nil else { throw ArchiveError.invalid("上一次设备读取尚未结束，请稍后重新扫描。") }
        guard let deviceID = selectedDeviceID, let selected = cameras[deviceID] else {
            throw ArchiveError.invalid("请先选择通过数据线连接的 iPhone。")
        }
        await closeCurrentSession()
        try Task.checkCancellation()
        guard !requiresRestart, selectedDeviceID == deviceID, cameras[deviceID] === selected else {
            throw ArchiveError.invalid("设备连接已经改变，请重新查找设备。")
        }
        clearPlan()
        generation += 1
        let epoch = generation
        let context = CameraScanContext()
        scanContext = context
        let token = UUID().uuidString
        camera = selected; selected.delegate = self
        catalogFrozen = false
        context.deadline = Timer.scheduledTimer(withTimeInterval: 1800, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == epoch else { return }
                self.invalidate("全库扫描超时，已取消本次扫描；没有使用不完整的目录。请重新扫描。", notifyRevision: false)
            }
        }
        defer {
            context.deadline?.invalidate()
            if scanContext === context { scanContext = nil }
        }
        do {
            let requestedBeforeOpen = supportsOriginalPresentation(selected)
            if requestedBeforeOpen { selected.mediaPresentation = .originalAssets }
            try await openCatalog(selected)
            try checkGeneration(epoch)
            guard supportsOriginalPresentation(selected) else {
                throw ArchiveError.invalid("设备未提供可确认的原格式传输模式，本次不能保证原片，已停止扫描。")
            }
            // iPhone may advertise HEIF presentation only after the first full
            // catalog. Reopen after changing it so no converted catalog survives.
            if !requestedBeforeOpen || selected.mediaPresentation != .originalAssets {
                catalogFrozen = false
                selected.mediaPresentation = .originalAssets
                statusMessage = "正在切换原格式并重新读取完整目录…"
                await closeCurrentSession()
                try checkGeneration(epoch)
                camera = selected; selected.delegate = self
                selected.mediaPresentation = .originalAssets
                try await openCatalog(selected)
            }
            try checkGeneration(epoch)
            catalogFrozen = true
            try requireOriginalSession()
            trace(.catalogFrozen, device: selected)
            let allFiles = try collectFiles(selected)
            let catalogIDs = Dictionary(uniqueKeysWithValues: allFiles.map { (ObjectIdentifier($0), UUID().uuidString) })
            let supported = allFiles.filter { PublicCameraCatalog.kind(filename: filename($0)) != nil }
            var mapped: [PublicCameraFile] = []
            var records: [String: CameraFileRecord] = [:]
            var lastMetadataProgress: ContinuousClock.Instant?
            for (index, file) in supported.enumerated() {
                try checkGeneration(epoch)
                try requireOriginalSession()
                guard file.device === selected else { throw ArchiveError.invalid("目录文件不属于当前设备会话，请重新扫描。") }
                // Keep every read and validation, but avoid rebuilding SwiftUI
                // for every cached metadata result in a large device catalog.
                let now = ContinuousClock.now
                if lastMetadataProgress.map({ $0.duration(to: now) >= .milliseconds(250) }) ?? true
                    || index == supported.count - 1 {
                    lastMetadataProgress = now
                    statusMessage = "正在检查全部原件的公开日期和位置元数据：\(index + 1) / \(supported.count)。可随时取消。"
                    progress(ScanProgress(visitedFiles: index + 1, currentFile: filename(file)))
                }
                let before = CameraFileRecord(file)
                let metadata = try await readMetadata(file)
                try checkGeneration(epoch)
                guard before.matchesIdentity(file) else { throw ArchiveError.invalid("读取元数据时目录文件发生变化，请重新扫描。") }
                let name = filename(file)
                guard let kind = PublicCameraCatalog.kind(filename: name) else { throw ArchiveError.invalid("设备文件类型发生变化，请重新扫描。") }
                let evidence = try PublicCameraMetadata.resolve(metadata: metadata, catalogDate: file.creationDate,
                    exifDate: file.exifCreationDate, gpsString: file.gpsString,
                    timeZone: TimeZone(identifier: request.timeZoneIdentifier)!)
                let id = catalogIDs[ObjectIdentifier(file)]!
                let sidecars = try (file.sidecarFiles ?? []).compactMap { item -> PublicCameraSidecar? in
                    guard let sidecar = item as? ICCameraFile else { return nil }
                    guard let sidecarID = catalogIDs[ObjectIdentifier(sidecar)] else {
                        throw ArchiveError.invalid("公开伴随文件目录已变化，请重新扫描。")
                    }
                    return PublicCameraSidecar(id: sidecarID, name: filename(sidecar))
                }
                records[id] = CameraFileRecord(file)
                mapped.append(PublicCameraFile(id: id, name: name, size: file.fileSize, kind: kind,
                    relatedUUID: file.relatedUUID, evidence: evidence, sidecars: sidecars))
            }
            try checkGeneration(epoch)
            try requireOriginalSession()
            let plan = try PublicCameraCatalog.plan(files: mapped, request: request, deviceID: token,
                deviceName: selected.name ?? "iPhone")
            statusMessage = "公开日期检查完成，正在整理城市信息；请保持手机连接并解锁。"
            let allowsNetwork = allowsNetworkGeocoding
            let resolutionTask = Task { try await placeResolver.resolve(assets: plan.assets, progress: progress, allowsNetwork: allowsNetwork) }
            context.places = resolutionTask
            let resolution = try await withTaskCancellationHandler(operation: {
                try await resolutionTask.value
            }, onCancel: { resolutionTask.cancel() })
            context.places = nil
            try checkGeneration(epoch)
            try requireOriginalSession()
            let groups = try DevicePlaceSelection.groups(assets: plan.assets, resolvedPlaceNames: resolution.names)
            var issues = plan.report.issues
            let unresolved = plan.assets.filter { $0.coordinate != nil && resolution.names[$0.id] == nil }
            if !unresolved.isEmpty {
                issues.append(DeviceScanIssue(id: "places:unresolved", name: "城市名称查询",
                    message: "\(unresolved.count) 项素材有坐标，但未能查询到城市，已放入“位置未知”供手动选择。"))
            }
            let report = DeviceScanReport(request: request, deviceID: token, deviceName: plan.report.deviceName,
                files: plan.report.files, issues: issues, outsideRangeCount: plan.report.outsideRangeCount,
                ignoredCount: plan.report.ignoredCount + allFiles.count - supported.count)
            _ = try DevicePlaceSelection.report(from: report, groups: groups, selectedGroupIDs: [], selectedUnknownAssetIDs: [])
            scannedToken = token
            scannedItems = Dictionary(uniqueKeysWithValues: report.files.map { ($0.id, $0) })
            fileRecords = records
            locationGroups = groups
            lastPlaceResolution = resolution
            isReady = true
            if plan.assets.isEmpty {
                clearPlan()
                await closeCurrentSession()
                try checkGeneration(epoch)
            }
            let originCaptured = plan.assets.filter { $0.origin.verdict == .capturedHere }.count
            let originReview = plan.assets.filter { $0.origin.verdict == .needsReview }.count
            let originExcluded = plan.assets.filter { $0.origin.verdict == .excluded }.count
            statusMessage = "已找到所选日期内 \(plan.assets.count) 项素材：按公开拍摄信息推断，本机拍摄 \(originCaptured) 项、待确认 \(originReview) 项、已排除 \(originExcluded) 项。请核对后选择；预览和归档期间请保持手机连接并解锁。"
            return report
        } catch {
            let failure = context.failure ?? error
            // A stale task must not retire a newer scan started after its
            // cancellation. External invalidation has already begun closing.
            if generation == epoch {
                invalidate(failure is CancellationError ? "扫描已取消，手机读取连接正在关闭。" : failure.localizedDescription, error: failure, notifyRevision: false)
                await closeCurrentSession()
            }
            throw failure
        }
    }

    func prepare(report: DeviceScanReport) async throws {
        guard scannedToken == report.deviceID, report.canArchive, report.files.allSatisfy(matchesScannedItem) else {
            throw ArchiveError.invalid("请先选择完整可归档的素材。")
        }
        let checked = try DeviceMediaPlanner.scan(items: report.files, request: report.request,
            deviceID: report.deviceID, deviceName: report.deviceName, livePhotoImportMode: report.livePhotoImportMode)
        guard checked.canArchive, Set(checked.files.map(\.id)) == Set(report.files.map(\.id)), checked.files.count == report.files.count else {
            throw ArchiveError.invalid("归档计划缺少关联组件，请重新选择素材。")
        }
        preparedIDs = Set(report.files.map(\.id))
        preparedCheckIDs = preparedIDs.union(report.files.flatMap(\.companionIDs))
        try await validate(deviceID: report.deviceID)
    }

    func validate(deviceID: String) async throws {
        try Task.checkCancellation()
        guard scannedToken == deviceID, !preparedIDs.isEmpty else { throw ArchiveError.invalid("扫描结果已经失效，请重新扫描。") }
        try requireOriginalSession()
        guard preparedCheckIDs.allSatisfy({ fileRecords[$0]?.matchesCurrent() == true }) else {
            invalidate("原件目录已变化，当前归档计划已失效。")
            throw ArchiveError.invalid("原件目录已变化，请重新扫描。")
        }
    }

    func read(item: DeviceMediaItem, offset: Int64, length: Int, deviceID: String) async throws -> Data {
        try Task.checkCancellation()
        guard scannedToken == deviceID, preparedIDs.contains(item.id), matchesScannedItem(item),
              let record = fileRecords[item.id], record.matchesCurrent(), offset >= 0, offset < item.size,
              length > 0, length <= 4 * 1_048_576, Int64(length) <= item.size - offset else {
            throw ArchiveError.invalid("素材清单或读取范围已失效，请重新扫描。")
        }
        try requireOriginalSession()
        let data: Data = try await request(seconds: 60, timeoutMessage: "原件读取超时，已关闭本次会话；请重新扫描。") { complete in
            record.file.requestReadData(atOffset: offset, length: Int64(length)) { data, error in
                DispatchQueue.main.async {
                    if let error { complete(.failure(Self.frameworkError("无法读取设备原件", error))) }
                    else if let data { complete(.success(data)) }
                    else { complete(.failure(ArchiveError.invalid("设备没有返回原件数据。"))) }
                }
            }
        }
        try Task.checkCancellation()
        try requireOriginalSession()
        guard scannedToken == deviceID, record.matchesCurrent(), !data.isEmpty, data.count <= length else {
            throw ArchiveError.invalid("手机返回的素材数据或目录状态不完整，未将此文件计为成功。")
        }
        return data
    }

    func finishAccess() async {
        clearPlan()
        await closeCurrentSession()
        if !requiresRestart { statusMessage = "已结束手机读取。下次归档请重新扫描。" }
    }

    private func matchesScannedItem(_ item: DeviceMediaItem) -> Bool {
        guard let original = scannedItems[item.id] else { return false }
        return original.name == item.name && original.size == item.size && original.kind == item.kind &&
            original.captureDay == item.captureDay && original.hasDateConflict == item.hasDateConflict &&
            original.dateBasis == item.dateBasis && Set(original.companionIDs) == Set(item.companionIDs) &&
            original.companionIDs.count == item.companionIDs.count
    }

    private func filename(_ file: ICCameraFile) -> String {
        DeviceMediaFilename.resolve(name: file.name, originalFilename: file.originalFilename)
    }

    private func clearPlan() {
        scannedToken = nil; scannedItems = [:]; fileRecords = [:]
        metadataFile = nil
        preparedIDs = []; preparedCheckIDs = []; locationGroups = []; lastPlaceResolution = nil
    }

    private func invalidate(_ message: String, error: Error? = nil, notifyRevision: Bool = true) {
        catalogOpenState.retire()
        trace(.retired, device: camera, error: error)
        let failure = error ?? ArchiveError.invalid(message)
        if scanContext?.failure == nil { scanContext?.failure = failure }
        scanContext?.places?.cancel()
        generation += 1
        catalogFrozen = false
        clearPlan()
        isReady = false
        statusMessage = message
        pendingFailure?(failure)
        if notifyRevision { catalogRevision += 1 }
        beginClose()
    }

    private func checkGeneration(_ expected: Int) throws {
        try Task.checkCancellation()
        guard generation == expected, !requiresRestart else { throw ArchiveError.invalid("手机连接或目录已改变，本次扫描已失效。") }
    }

    private func supportsOriginalPresentation(_ device: ICCameraDevice) -> Bool {
        device.capabilities.contains(ICDeviceCapability.cameraDeviceSupportsHEIF.rawValue)
    }

    private func requireOriginalSession() throws {
        guard !requiresRestart, !closingSession, catalogFrozen, let camera, camera.hasOpenSession,
              camera.transportType == ICDeviceTransport.transportTypeUSB.rawValue, camera.usbVendorID == 0x05ac,
              !camera.isAccessRestrictedAppleDevice, supportsOriginalPresentation(camera),
              camera.mediaPresentation == .originalAssets,
              selectedDeviceID.flatMap({ cameras[$0] }) === camera else {
            throw ArchiveError.invalid("原格式设备会话已失效，请保持手机连接、解锁并重新扫描。")
        }
    }

    private func openCatalog(_ device: ICCameraDevice) async throws {
        catalogFrozen = false
        catalogPhase += 1
        statusMessage = "正在打开公开 USB 会话并等待完整目录，请保持手机解锁…"
        let _: Void = try await request(seconds: 180, timeoutMessage: "等待设备完整目录超时，已取消扫描。请解锁手机后重试。") { complete in
            self.catalogCompletion = complete
            let action = self.catalogOpenState.begin()
            self.trace(.catalogPhaseBegan, device: device, action: action)
            self.performCatalogAction(action, device: device)
        }
    }

    private func collectFiles(_ device: ICCameraDevice) throws -> [ICCameraFile] {
        var seen = Set<ObjectIdentifier>()
        var files: [ICCameraFile] = []
        var pending = (device.mediaFiles ?? []) + (device.contents ?? [])
        while let item = pending.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            guard seen.count <= 100_000 else { throw ArchiveError.invalid("设备目录超过本版支持的完整扫描规模，未使用截断结果。") }
            if let file = item as? ICCameraFile {
                files.append(file)
                pending.append(contentsOf: file.sidecarFiles ?? [])
            } else if let folder = item as? ICCameraFolder {
                pending.append(contentsOf: folder.contents ?? [])
            }
        }
        return files.sorted { filename($0) < filename($1) }
    }

    private func readMetadata(_ file: ICCameraFile) async throws -> [AnyHashable: Any] {
        let epoch = generation
        metadataFile = file
        defer { if generation == epoch, metadataFile === file { metadataFile = nil } }
        return try await request(seconds: 15, timeoutMessage: "设备元数据读取超时，已取消整个扫描；没有跳过未检查的原件。") { complete in
            file.requestMetadataDictionary(options: nil) { metadata, error in
                DispatchQueue.main.async {
                    if let error {
                        let native = error as NSError
                        if native.domain == ICErrorDomain, native.code == ICReturnMetadataError.Code.notAvailable.rawValue {
                            // A documented absence is not a transport failure.
                            // The date resolver visibly labels any fallback.
                            complete(.success([:]))
                        } else { complete(.failure(Self.frameworkError("无法读取公开元数据", error))) }
                    }
                    else { complete(.success(metadata ?? [:])) }
                }
            }
        }
    }

    /// One outstanding native request, resumed exactly once. Late callbacks
    /// cannot finish another request or a later scan after cancellation.
    private func request<T>(seconds: TimeInterval, timeoutMessage: String,
                            begin: (@escaping (Result<T, Error>) -> Void) -> Void) async throws -> T {
        try Task.checkCancellation()
        guard pendingID == nil else { throw ArchiveError.invalid("设备已有读取请求，请等待结束后再试。") }
        let id = UUID()
        let epoch = generation
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { continuation in
                pendingID = id
                let complete: (Result<T, Error>) -> Void = { [weak self] result in
                    guard let self, self.pendingID == id else { return }
                    self.pendingID = nil; self.pendingFailure = nil
                    self.requestDeadline?.invalidate(); self.requestDeadline = nil
                    self.catalogCompletion = nil
                    continuation.resume(with: result)
                }
                pendingFailure = { complete(.failure($0)) }
                requestDeadline = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.pendingID == id else { return }
                        self.trace(.requestTimedOut, device: self.camera)
                        self.invalidate(timeoutMessage, notifyRevision: false)
                    }
                }
                if Task.isCancelled { complete(.failure(CancellationError())) }
                else { begin(complete) }
            }
        }, onCancel: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == epoch, self.pendingID == id else { return }
                self.invalidate("设备读取已取消，请重新扫描。", error: CancellationError(), notifyRevision: false)
            }
        })
    }

    private func closeCurrentSession() async {
        guard camera != nil, !requiresRestart else { return }
        await withCheckedContinuation { continuation in
            closeWaiters.append(continuation)
            beginClose()
        }
    }

    private func beginClose() {
        guard let camera, !closingSession, !requiresRestart else { return }
        catalogOpenState.retire()
        catalogFrozen = false; closingSession = true; isReady = false
        trace(.closeRequested, device: camera)
        let requestID = UUID()
        closeRequestID = requestID
        closeDeadline = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.closingSession, self.closeRequestID == requestID else { return }
                self.requiresRestart = true
                self.statusMessage = "设备未确认关闭读取会话。请退出并重新打开应用，再连接手机。"
                self.finishClose(acknowledged: false)
            }
        }
        camera.requestCloseSession()
    }

    private func finishClose(acknowledged: Bool) {
        closeDeadline?.invalidate(); closeDeadline = nil
        closeRequestID = nil
        closingSession = false
        catalogOpenState.retire()
        if acknowledged { camera?.delegate = nil; camera = nil }
        isReady = !requiresRestart && selectedDeviceID.flatMap({ cameras[$0] }) != nil
        let waiters = closeWaiters; closeWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    private func finishDiscovery() {
        guard isDiscovering else { return }
        discoveryDeadline?.invalidate(); discoveryDeadline = nil
        isDiscovering = false
        statusMessage = devices.isEmpty
            ? "未发现 USB 连接的 iPhone。请连接数据线、解锁并信任此 Mac，再查找设备。"
            : "已找到 USB 设备。请选择 iPhone；扫描和归档期间请保持连接并解锁。"
    }

    private static func frameworkError(_ prefix: String, _ error: Error) -> Error {
        ArchiveError.invalid("\(prefix)（系统错误 \((error as NSError).code)），请检查连接、解锁状态后重试。")
    }

    private enum StateEvent: String {
        case browserStarted, deviceDiscovered, deviceRemoved, catalogPhaseBegan
        case openAcknowledgement, encounteredError, restrictionEnabled, restrictionRemoved
        case completeCatalogCallback, catalogDecision, catalogFrozen
        case closeRequested, closeAcknowledgement, cancelRequested, requestTimedOut, retired
    }

    /// Fixed labels and scalar state only. Never log names, UUIDs, file objects,
    /// error descriptions/userInfo, metadata, coordinates, or device contents.
    private func trace(_ event: StateEvent, device: ICCameraDevice? = nil, error: Error? = nil,
                       action: CameraCatalogOpenState.Action = .none) {
        let state = catalogOpenState.diagnosticState
        let native = error.map { $0 as NSError }
        let domain: String
        switch native?.domain {
        case nil: domain = "none"
        case ICErrorDomain: domain = "ICErrorDomain"
        case NSCocoaErrorDomain: domain = "NSCocoaErrorDomain"
        default: domain = "other"
        }
        let code = native?.code ?? 0
        let hasSession = device?.hasOpenSession ?? false
        let restricted = device?.isAccessRestrictedAppleDevice ?? false
        let percent = min(device?.contentCatalogPercentCompleted ?? 0, 100)
        let heif = device.map(supportsOriginalPresentation) ?? false
        let presentation = heif ? device!.mediaPresentation.rawValue : 0
        let current = device != nil && camera === device
        Self.stateLogger.notice("event=\(event.rawValue, privacy: .public) phase=\(self.catalogPhase, privacy: .public) action=\(action.rawValue, privacy: .public) domain=\(domain, privacy: .public) code=\(code, privacy: .public) current=\(current, privacy: .public) session=\(hasSession, privacy: .public) restricted=\(restricted, privacy: .public) percent=\(percent, privacy: .public) heif=\(heif, privacy: .public) presentation=\(presentation, privacy: .public) active=\(state.active, privacy: .public) pending=\(state.pending, privacy: .public) acknowledged=\(state.acknowledged, privacy: .public) failedLocked=\(state.failedLocked, privacy: .public) complete=\(state.complete, privacy: .public) waiting=\(state.waiting, privacy: .public) removed=\(state.removed, privacy: .public) retried=\(state.retried, privacy: .public) frozen=\(self.catalogFrozen, privacy: .public) closing=\(self.closingSession, privacy: .public)")
    }

    private func disconnected(_ device: ICDevice) {
        trace(.deviceRemoved, device: device as? ICCameraDevice)
        let id = cameras.first(where: { $0.value === device })?.key
        let wasActive = camera === device
        guard id != nil || wasActive else { return }
        if let id { cameras[id] = nil; devices.removeAll { $0.id == id } }
        if wasActive {
            // Removal is definitive retirement of this object. Waiting for an
            // impossible close ACK must not prevent discovering a new device.
            camera?.delegate = nil; camera = nil
            requiresRestart = false
        }
        if let id, selectedDeviceID == id { selectedDeviceID = nil }
        else if wasActive { invalidate("手机已断开连接，请重新连接并扫描。") }
        if wasActive { finishClose(acknowledged: true) }
    }
}

@MainActor
private final class CameraScanContext {
    var deadline: Timer?
    var places: Task<PlaceResolutionResult, Error>?
    var failure: Error?
}

/// Catalog identity is checked before metadata, before/after reads, and before
/// archive completion. It is session-local and is never used after reconnecting.
@MainActor
private struct CameraFileRecord {
    let file: ICCameraFile
    private let name: String?
    private let originalFilename: String?
    private let size: Int64
    private let modified: Date?
    private let created: Date?
    private let fileModified: Date?
    private let fileCreated: Date?
    private let objectHandle: UInt32
    private let device: ICCameraDevice?
    private let related: String?
    private let group: String?
    private let sidecarObjects: Set<ObjectIdentifier>
    init(_ file: ICCameraFile) {
        self.file = file; name = file.name; originalFilename = file.originalFilename
        size = file.fileSize; modified = file.modificationDate; created = file.creationDate
        fileModified = file.fileModificationDate; fileCreated = file.fileCreationDate
        objectHandle = file.ptpObjectHandle; device = file.device
        related = file.relatedUUID; group = file.groupUUID
        sidecarObjects = Set((file.sidecarFiles ?? []).map(ObjectIdentifier.init))
    }
    func matchesIdentity(_ candidate: ICCameraFile) -> Bool {
        file === candidate && name == candidate.name && originalFilename == candidate.originalFilename &&
            size == candidate.fileSize && modified == candidate.modificationDate &&
            fileModified == candidate.fileModificationDate && fileCreated == candidate.fileCreationDate &&
            objectHandle == candidate.ptpObjectHandle && device === candidate.device &&
            related == candidate.relatedUUID && group == candidate.groupUUID &&
            sidecarObjects == Set((candidate.sidecarFiles ?? []).map(ObjectIdentifier.init))
    }
    func matchesCurrent() -> Bool { matchesIdentity(file) && created == file.creationDate }
}

// The SDK specifies main-thread device delegate callbacks. Native completion
// blocks are separately marshalled to main because their queues are unspecified.
extension IPhoneSource: @preconcurrency ICDeviceBrowserDelegate, @preconcurrency ICCameraDeviceDelegate {
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard self.browser === browser, let candidate = device as? ICCameraDevice,
              candidate.transportType == ICDeviceTransport.transportTypeUSB.rawValue,
              candidate.usbVendorID == 0x05ac,
              !cameras.values.contains(where: { $0 === candidate }) else { return }
        let id = UUID().uuidString
        cameras[id] = candidate
        devices.append(ConnectedPhone(id: id, name: candidate.name ?? "iPhone"))
        trace(.deviceDiscovered, device: candidate)
        if !moreComing { finishDiscovery() }
    }
    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        guard self.browser === browser else { return }
        disconnected(device)
    }
    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        trace(.openAcknowledgement, device: device as? ICCameraDevice, error: error)
        guard camera === device, let camera = device as? ICCameraDevice else { return }
        if closingSession || requiresRestart {
            if error == nil { device.requestCloseSession() }
            return
        }
        if let error {
            if canWaitForCatalogAccess, Self.isPasscodeLocked(error) {
                statusMessage = Self.waitingForMediaAccessMessage
                performCatalogAction(catalogOpenState.receivedOpenAcknowledgement(.passcodeLocked,
                    hasOpenSession: camera.hasOpenSession, accessRestricted: camera.isAccessRestrictedAppleDevice), device: camera)
                return
            }
            invalidate(Self.frameworkError("无法打开 USB 会话", error).localizedDescription, notifyRevision: false)
            return
        }
        statusMessage = "USB 会话已打开，正在等待完整目录；请保持手机解锁。"
        performCatalogAction(catalogOpenState.receivedOpenAcknowledgement(.opened,
            hasOpenSession: camera.hasOpenSession, accessRestricted: camera.isAccessRestrictedAppleDevice), device: camera)
    }
    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        trace(.closeAcknowledgement, device: device as? ICCameraDevice, error: error)
        guard camera === device else { return }
        if closingSession || requiresRestart {
            if error != nil { requiresRestart = true; statusMessage = "设备未能确认关闭会话，请退出并重新打开应用。" }
            finishClose(acknowledged: error == nil)
        } else {
            if error == nil { camera?.delegate = nil; camera = nil }
            else { requiresRestart = true }
            invalidate("设备读取会话意外关闭，请重新扫描。")
            finishClose(acknowledged: error == nil)
        }
    }
    func didRemove(_ device: ICDevice) {
        disconnected(device)
    }
    func device(_ device: ICDevice, didEncounterError error: Error?) {
        trace(.encounteredError, device: device as? ICCameraDevice, error: error)
        guard camera === device, let error, !closingSession else { return }
        if canWaitForCatalogAccess, Self.isPasscodeLocked(error) {
            catalogOpenState.receivedPasscodeLocked()
            statusMessage = Self.waitingForMediaAccessMessage
            return
        }
        invalidate(Self.frameworkError("设备读取中断", error).localizedDescription, notifyRevision: scanContext == nil)
    }
    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        trace(.completeCatalogCallback, device: device)
        guard camera === device, !closingSession, !requiresRestart, catalogCompletion != nil else { return }
        performCatalogAction(catalogOpenState.receivedCompleteCatalog(hasOpenSession: device.hasOpenSession,
            accessRestricted: device.isAccessRestrictedAppleDevice), device: device)
    }
    private var canWaitForCatalogAccess: Bool {
        catalogOpenState.isActive && catalogCompletion != nil && !catalogFrozen && !closingSession && !requiresRestart
    }
    private static var waitingForMediaAccessMessage: String {
        "iPhone 的媒体访问尚未解除限制。请在手机上用密码解锁，并打开“照片”保持图库显示；本次扫描会等待恢复，也可取消。"
    }
    private static func isPasscodeLocked(_ error: Error) -> Bool {
        let native = error as NSError
        return native.domain == ICErrorDomain && native.code == ICReturn.Code.deviceIsPasscodeLocked.rawValue
    }
    private func performCatalogAction(_ action: CameraCatalogOpenState.Action, device: ICCameraDevice) {
        trace(.catalogDecision, device: device, action: action)
        guard camera === device, !closingSession, !requiresRestart, let complete = catalogCompletion else { return }
        switch action {
        case .none: break
        case .requestOpen: device.requestOpenSession()
        case .ready: complete(.success(()))
        }
    }
    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        if self.camera === camera, catalogFrozen, !items.isEmpty { invalidate("手机目录新增了素材，已使当前结果失效，请重新扫描。") }
    }
    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {
        if self.camera === camera, catalogFrozen, !items.isEmpty { invalidate("手机目录移除了素材，已使当前结果失效，请重新扫描。") }
    }
    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {
        if self.camera === camera, catalogFrozen, !items.isEmpty { invalidate("手机目录文件名改变，已使当前结果失效，请重新扫描。") }
    }
    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {
        if self.camera === camera, catalogFrozen,
           !supportsOriginalPresentation(camera) || camera.mediaPresentation != .originalAssets {
            invalidate("设备原格式传输能力已变化，请重新扫描。")
        }
    }
    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
        trace(.restrictionEnabled, device: device as? ICCameraDevice)
        guard camera === device else { return }
        if catalogFrozen { invalidate("手机访问受限，请解锁后重新扫描。") }
        else if canWaitForCatalogAccess {
            catalogOpenState.receivedAccessRestriction()
            statusMessage = Self.waitingForMediaAccessMessage
        }
    }
    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {
        trace(.restrictionRemoved, device: device as? ICCameraDevice)
        guard canWaitForCatalogAccess, let camera = device as? ICCameraDevice, self.camera === camera else { return }
        statusMessage = "手机媒体访问限制已解除，正在等待完整目录；请保持连接并解锁。"
        performCatalogAction(catalogOpenState.receivedAccessRemoval(hasOpenSession: camera.hasOpenSession,
            accessRestricted: camera.isAccessRestrictedAppleDevice), device: camera)
    }
    func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
    func cameraDevice(_ camera: ICCameraDevice, shouldGetThumbnailOf item: ICCameraItem) -> Bool { false }
    func cameraDevice(_ camera: ICCameraDevice, shouldGetMetadataOf item: ICCameraItem) -> Bool {
        self.camera === camera && !closingSession && metadataFile === item
    }
}
