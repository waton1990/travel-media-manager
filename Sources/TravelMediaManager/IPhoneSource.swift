import AppKit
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
            guard !settingSelectionInternally, selectedDeviceID != oldValue else { return }
            invalidate("设备选择已改变，请重新扫描。")
            if camera == nil {
                isReady = selectedDeviceID.flatMap { cameras[$0] } != nil
                if isReady, let sel = selectedDeviceID {
                    statusMessage = "已选择 \(devices.first(where: { $0.id == sel })?.name ?? "iPhone")，点击「扫描素材」即可开始。"
                }
            }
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
    private var settingSelectionInternally = false
    private var trackedObjectIDs = Set<ObjectIdentifier>()
    private var closeWaiters: [CheckedContinuation<Void, Never>] = []
    private var catalogCompletion: ((Result<Void, Error>) -> Void)?
    private var pendingID: UUID?
    private var pendingFailure: ((Error) -> Void)?
    private var requestDeadline: Timer?
    private var metadataFile: ICCameraFile?
    private var scannedToken: String?
    private var scannedItems: [String: DeviceMediaItem] = [:]
    private var fileRecords: [String: CameraFileRecord] = [:]
    private var assetPrimaryFiles: [String: ICCameraFile] = [:]
    private var thumbnailActive = 0
    private var thumbnailWaiters: [CheckedContinuation<Void, Never>] = []
    private var preparedIDs = Set<String>()
    private var preparedCheckIDs = Set<String>()
    /// Coordinates are matched locally by the bundled offline city index first.
    /// Network geocoding is opt-in and only runs when the offline index misses.
    @Published var allowsNetworkGeocoding = false
    private let placeResolver = PlaceNameResolver(offlineLookup: { coordinate in OfflineCityIndex.lookup(coordinate) })

    /// ICDeviceBrowser owns ICCameraDevice instances for its lifetime. Stopping a
    /// browser and creating a replacement in the same process does not reliably
    /// re-deliver the already-known iPhone, whereas keeping one browser running
    /// preserves device identity across session close/reopen and USB replug.
    private func ensureBrowser() {
        if let browser {
            browser.delegate = self
            return
        }
        let next = ICDeviceBrowser()
        browser = next
        next.delegate = self
        next.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue)!
        next.start()
        trace(.browserStarted)
    }

    func start() {
        guard scanContext == nil else { return }
        discovery?.cancel(); discovery = nil
        discoveryDeadline?.invalidate(); discoveryDeadline = nil
        isDiscovering = false
        ensureBrowser()
        if devices.isEmpty {
            isDiscovering = true
            statusMessage = "正在查找通过数据线连接的 iPhone…"
            let targetBrowser = browser
            discoveryDeadline = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.browser === targetBrowser else { return }
                    self.finishDiscovery()
                }
            }
        } else {
            statusMessage = "已找到 USB 设备。请选择 iPhone；扫描和归档期间请保持连接并解锁。"
            if selectedDeviceID.flatMap({ cameras[$0] }) == nil, let first = devices.first {
                setSelectedDeviceID(first.id)
                isReady = true
            }
        }
    }

    func stop() {
        discovery?.cancel(); discovery = nil
        discoveryDeadline?.invalidate(); discoveryDeadline = nil
        isDiscovering = false
        // Close only the camera session, never the browser or its device list.
        invalidate("已关闭手机读取连接。")
        statusMessage = "已关闭手机读取连接。"
    }

    func cancelPendingReads() {
        trace(.cancelRequested, device: camera)
        invalidate("已停止手机读取。请重新扫描后再归档。", error: CancellationError())
        if camera == nil { isReady = selectedDeviceID.flatMap({ cameras[$0] }) != nil }
    }

    private func setSelectedDeviceID(_ value: String?) {
        settingSelectionInternally = true
        selectedDeviceID = value
        settingSelectionInternally = false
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
        guard selectedDeviceID == deviceID, cameras[deviceID] === selected else {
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
                self.invalidate("手机扫描超时，已取消本次扫描；没有使用不完整的目录。请重新扫描。", notifyRevision: false)
            }
        }
        defer {
            context.deadline?.invalidate()
            if scanContext === context { scanContext = nil }
        }
        do {
            // Set originalAssets before the first open: iPhone advertises HEIF capability
            // during open and honors this presentation on the first catalog, avoiding
            // an unnecessary close (which relocks media access and invalidates device).
            selected.mediaPresentation = .originalAssets
            try await openCatalog(selected)
            try checkGeneration(epoch)
            guard supportsOriginalPresentation(selected) else {
                throw ArchiveError.invalid("设备未提供可确认的原格式传输模式，本次不能保证原片，已停止扫描。")
            }
            if selected.mediaPresentation != .originalAssets {
                catalogFrozen = false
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
            // Primary list is mediaFiles (photos/videos), plus only their direct
            // photo/video sidecars for Live Photo pairing. Never walk folder trees
            // into standalone AAE/companion entries or non-library items.
            let collected = collectFiles(selected)
            let allFiles = collected.files
            trackedObjectIDs = Set(allFiles.map { ObjectIdentifier($0) })
            let catalogIDs = Dictionary(uniqueKeysWithValues: allFiles.map { (ObjectIdentifier($0), UUID().uuidString) })
            let supported = allFiles
            let timeZone = TimeZone(identifier: request.timeZoneIdentifier)!
            let candidates = collected.primaryFiles.map {
                MetadataCatalogCandidate(id: catalogIDs[ObjectIdentifier($0)]!,
                    relatedUUID: $0.relatedUUID, catalogDate: $0.creationDate)
            }
            var inspectIDs = try PublicCameraCatalog.metadataInspectionIDs(
                candidates: candidates, request: request)
            // Also inspect metadata for the inspected primary files' direct sidecars.
            for primary in collected.primaryFiles {
                let id = catalogIDs[ObjectIdentifier(primary)]!
                if inspectIDs.contains(id) {
                    for item in primary.sidecarFiles ?? [] {
                        if let sidecar = item as? ICCameraFile,
                           let sidecarID = catalogIDs[ObjectIdentifier(sidecar)] { inspectIDs.insert(sidecarID) }
                    }
                }
            }
            var mapped: [PublicCameraFile] = []
            var records: [String: CameraFileRecord] = [:]
            var inspectedIndex = 0
            var lastProgressEmit: ContinuousClock.Instant?
            let metadataTotal = supported.filter { inspectIDs.contains(catalogIDs[ObjectIdentifier($0)]!) }.count
            for file in supported {
                try checkGeneration(epoch)
                try requireOriginalSession()
                guard file.device === selected else { throw ArchiveError.invalid("目录文件不属于当前设备会话，请重新扫描。") }
                let name = filename(file)
                guard let kind = PublicCameraCatalog.kind(filename: name) else { throw ArchiveError.invalid("设备文件类型发生变化，请重新扫描。") }
                let id = catalogIDs[ObjectIdentifier(file)]!
                let evidence: CameraCaptureEvidence
                if inspectIDs.contains(id) {
                    inspectedIndex += 1
                    let now = ContinuousClock.now
                    if lastProgressEmit == nil || now.duration(to: lastProgressEmit!) >= .milliseconds(250)
                        || inspectedIndex == metadataTotal {
                        lastProgressEmit = now
                        statusMessage = "正在检查旅行日期附近的公开拍摄元数据：\(inspectedIndex) / \(metadataTotal)（已按目录日期预筛，无需全库逐个读取）。可随时取消。"
                        progress(ScanProgress(visitedFiles: inspectedIndex, currentFile: name))
                    }
                    let metadata = try await readMetadataResilient(file, epoch: epoch)
                    try checkGeneration(epoch)
                    evidence = try PublicCameraMetadata.resolve(metadata: metadata, catalogDate: file.creationDate,
                        exifDate: file.exifCreationDate, gpsString: file.gpsString, timeZone: timeZone)
                } else if collected.companionOnlyIDs.contains(ObjectIdentifier(file)) {
                    // Companion outside the travel window (or not linked to an
                    // inspected primary): let plan() inherit its group mate's date.
                    evidence = CameraCaptureEvidence(
                        date: DeviceDateResolution(day: nil, basis: "关联组件随主素材日期", warning: nil),
                        observedDays: [], coordinate: nil)
                } else {
                    // Far outside the travel window by public catalog creationDate
                    // (±7 day margin): no USB metadata request needed to exclude it.
                    evidence = try PublicCameraMetadata.resolve(metadata: nil, catalogDate: file.creationDate,
                        exifDate: file.exifCreationDate, gpsString: file.gpsString, timeZone: timeZone)
                }
                let sidecars = (file.sidecarFiles ?? []).compactMap { item -> PublicCameraSidecar? in
                    guard let sidecar = item as? ICCameraFile,
                          PublicCameraCatalog.kind(filename: filename(sidecar)) != nil,
                          let sidecarID = catalogIDs[ObjectIdentifier(sidecar)] else { return nil }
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
            let inferred = CityTimeInference.infer(assets: plan.assets, resolvedPlaceNames: resolution.names)
            let groups = try DevicePlaceSelection.groups(assets: plan.assets, resolvedPlaceNames: resolution.names, inferredPlaces: inferred)
            var issues = plan.report.issues
            let unresolved = plan.assets.filter {
                guard let resolved = resolution.names[$0.id], !resolved.isEmpty, $0.coordinate != nil else { return inferred[$0.id] == nil }
                return false
            }.count
            if unresolved > 0 {
                issues.append(DeviceScanIssue(id: "places:unresolved", name: "位置未知素材",
                    message: "\(unresolved) 项素材没有可确认的城市，且前后 12 小时内也没有可参考的有定位素材，已保留在“位置未知”（可直接勾选该组，或展开核对）。"))
            }
            if !inferred.isEmpty {
                issues.append(DeviceScanIssue(id: "places:inferred", name: "按时间推断城市",
                    message: "\(inferred.count) 项没有定位信息的素材已参考前后有定位的照片归入城市，并标有“按时间推断”；展开对应城市即可核对或取消个别素材。"))
            }
            if context.addedItems > 0 {
                issues.append(DeviceScanIssue(id: "catalog:added-during-scan", name: "扫描期间手机有新增素材",
                    message: "扫描过程中手机新增了 \(context.addedItems) 个文件，本次结果仍按开始扫描时的目录整理，不影响当前已选素材；如需包含新增内容，可在完成后重新扫描。"))
            }
            let report = DeviceScanReport(request: request, deviceID: token, deviceName: plan.report.deviceName,
                files: plan.report.files, issues: issues, outsideRangeCount: plan.report.outsideRangeCount,
                ignoredCount: plan.report.ignoredCount + allFiles.count - supported.count)
            _ = try DevicePlaceSelection.report(from: report, groups: groups, selectedGroupIDs: [], selectedUnknownAssetIDs: [])
            scannedToken = token
            scannedItems = Dictionary(uniqueKeysWithValues: report.files.map { ($0.id, $0) })
            fileRecords = records
            assetPrimaryFiles = [:]
            for asset in plan.assets {
                let primaryID = asset.fileIDs.first { scannedItems[$0]?.kind == asset.kind } ?? asset.fileIDs.first
                if let primaryID, let file = records[primaryID]?.file { assetPrimaryFiles[asset.id] = file }
            }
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
        statusMessage = "已结束手机读取。下次归档请重新扫描。"
    }

    private func matchesScannedItem(_ item: DeviceMediaItem) -> Bool {
        guard let original = scannedItems[item.id] else { return false }
        // Destination filename may be disambiguated with a numeric suffix for
        // cross-city duplicates; device identity is bound by id and companions.
        return original.size == item.size && original.kind == item.kind &&
            original.captureDay == item.captureDay && original.hasDateConflict == item.hasDateConflict &&
            original.dateBasis == item.dateBasis && Set(original.companionIDs) == Set(item.companionIDs) &&
            original.companionIDs.count == item.companionIDs.count
    }

    private func filename(_ file: ICCameraFile) -> String {
        DeviceMediaFilename.resolve(name: file.name, originalFilename: file.originalFilename)
    }

    private func clearPlan() {
        scannedToken = nil; scannedItems = [:]; fileRecords = [:]; assetPrimaryFiles = [:]
        metadataFile = nil; trackedObjectIDs = []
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
        guard generation == expected else { throw ArchiveError.invalid("手机连接或目录已改变，本次扫描已失效。") }
    }

    private func supportsOriginalPresentation(_ device: ICCameraDevice) -> Bool {
        device.capabilities.contains(ICDeviceCapability.cameraDeviceSupportsHEIF.rawValue)
    }

    private func requireOriginalSession() throws {
        guard !closingSession, catalogFrozen, let camera, camera.hasOpenSession,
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

    private struct CollectedCatalog {
        let files: [ICCameraFile]
        let primaryFiles: [ICCameraFile]
        let companionOnlyIDs: Set<ObjectIdentifier>
    }

    /// Primary scope is ICCameraDevice.mediaFiles (the public photo/movie list),
    /// plus direct photo/video sidecarFiles of those items so Live Photo mates are
    /// present for PublicCameraCatalog.plan. Folder `contents` is never walked as
    /// standalone items, which previously added extra internal component entries.
    private func collectFiles(_ device: ICCameraDevice) -> CollectedCatalog {
        let primarySupported = (device.mediaFiles ?? []).compactMap { $0 as? ICCameraFile }.filter {
            PublicCameraCatalog.kind(filename: filename($0)) != nil
        }
        var byObject: [ObjectIdentifier: ICCameraFile] = [:]
        var primaryOrder: [ICCameraFile] = []
        for file in primarySupported where byObject[ObjectIdentifier(file)] == nil {
            byObject[ObjectIdentifier(file)] = file
            primaryOrder.append(file)
        }
        let primaryObjectIDs = Set(byObject.keys)
        for primary in primaryOrder {
            for item in primary.sidecarFiles ?? [] {
                guard let sidecar = item as? ICCameraFile,
                      PublicCameraCatalog.kind(filename: filename(sidecar)) != nil,
                      byObject[ObjectIdentifier(sidecar)] == nil else { continue }
                guard byObject.count < 100_000 else { continue }
                byObject[ObjectIdentifier(sidecar)] = sidecar
            }
        }
        let companionOnly = Set(byObject.keys).subtracting(primaryObjectIDs)
        return CollectedCatalog(
            files: byObject.values.sorted { filename($0) < filename($1) },
            primaryFiles: primaryOrder,
            companionOnlyIDs: companionOnly)
    }

    private func readMetadataResilient(_ file: ICCameraFile, epoch: Int) async throws -> [AnyHashable: Any] {
        for attempt in 0..<2 {
            try checkGeneration(epoch)
            try requireOriginalSession()
            do { return try await readMetadata(file) }
            catch is CancellationError { throw CancellationError() }
            catch {
                // Per-file metadata failure or non-session timeout must not abort
                // a multi-minute scan. One retry, then catalog-date fallback with a
                // visible non-blocking warning from the date resolver.
                try checkGeneration(epoch)
                try requireOriginalSession()
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    continue
                }
                return [:]
            }
        }
        return [:]
    }

    private func readMetadata(_ file: ICCameraFile) async throws -> [AnyHashable: Any] {
        let epoch = generation
        metadataFile = file
        defer { if generation == epoch, metadataFile === file { metadataFile = nil } }
        return try await request(seconds: 15, timeoutMessage: "单个文件元数据读取超时，已改用目录公开日期。",
                                 invalidateOnTimeout: false) { complete in
            file.requestMetadataDictionary(options: nil) { metadata, error in
                DispatchQueue.main.async {
                    if let error {
                        let native = error as NSError
                        if native.domain == ICErrorDomain, native.code == ICReturnMetadataError.Code.notAvailable.rawValue {
                            // A documented absence is not a transport failure.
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
                            invalidateOnTimeout: Bool = true,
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
                        if invalidateOnTimeout { self.invalidate(timeoutMessage, notifyRevision: false) }
                        else { self.pendingFailure?(ArchiveError.invalid(timeoutMessage)) }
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
        guard camera != nil else { return }
        await withCheckedContinuation { continuation in
            closeWaiters.append(continuation)
            beginClose()
        }
    }

    private func beginClose() {
        guard let camera, !closingSession else { return }
        catalogOpenState.retire()
        catalogFrozen = false; closingSession = true; isReady = false
        trace(.closeRequested, device: camera)
        let requestID = UUID()
        closeRequestID = requestID
        closeDeadline = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.closingSession, self.closeRequestID == requestID else { return }
                // Never permanently lock the user out of rediscovery after a slow
                // close. Detach the local camera reference and resume all waiters;
                // late close ACKs for the old object are ignored by identity guard.
                self.finishClose(acknowledged: true)
                self.statusMessage = "设备关闭会话响应较慢，已重置本地连接；请保持手机解锁，点击“查找设备”重新连接。"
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
        isReady = selectedDeviceID.flatMap({ cameras[$0] }) != nil
        let waiters = closeWaiters; closeWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    private func finishDiscovery() {
        guard isDiscovering else { return }
        discoveryDeadline?.invalidate(); discoveryDeadline = nil
        isDiscovering = false
        if devices.count == 1, selectedDeviceID == nil || selectedDeviceID.flatMap({ cameras[$0] }) == nil {
            setSelectedDeviceID(devices[0].id)
        }
        if selectedDeviceID == nil || selectedDeviceID.flatMap({ cameras[$0] }) == nil {
            statusMessage = devices.isEmpty
                ? "未发现 USB 连接的 iPhone。请连接数据线、解锁并信任此 Mac，再查找设备。"
                : "已找到 USB 设备。请选择 iPhone；扫描和归档期间请保持连接并解锁。"
        } else {
            if camera == nil { isReady = true }
            statusMessage = "已选择 \(devices.first(where: { $0.id == selectedDeviceID })?.name ?? "iPhone")，点击「扫描素材」即可开始（请保持手机解锁亮屏）。"
        }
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
        }
        if let id, selectedDeviceID == id { setSelectedDeviceID(nil) }
        if wasActive {
            invalidate("手机已断开连接，请重新连接并扫描。")
            finishClose(acknowledged: true)
        }
    }
}

private final class ThumbnailResumeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private var timer: Timer?

    func setTimer(_ value: Timer) {
        lock.lock()
        if done { lock.unlock(); value.invalidate(); return }
        timer = value
        lock.unlock()
    }

    func resume(_ cont: CheckedContinuation<Data?, Never>, value: Data?) {
        lock.lock()
        guard !done else { lock.unlock(); return }
        done = true
        timer?.invalidate()
        timer = nil
        lock.unlock()
        cont.resume(returning: value)
    }
}

@MainActor
private final class CameraScanContext {
    var deadline: Timer?
    var places: Task<PlaceResolutionResult, Error>?
    var failure: Error?
    var addedItems = 0
}

/// Catalog identity is checked before metadata, before/after reads, and before
/// archive completion. It is session-local and is never used after reconnecting.
/// ptpObjectHandle and filesystem timestamps can be populated lazily by IC after
/// metadata reads (fresh originalAssets objects can have handle 0), so they are
/// deliberately not treated as identity changes.
@MainActor
private struct CameraFileRecord {
    let file: ICCameraFile
    private let name: String?
    private let originalFilename: String?
    private let size: Int64
    private let device: ICCameraDevice?
    private let related: String?
    private let group: String?
    init(_ file: ICCameraFile) {
        self.file = file; name = file.name; originalFilename = file.originalFilename
        size = file.fileSize; device = file.device
        related = file.relatedUUID; group = file.groupUUID
    }
    func matchesIdentity(_ candidate: ICCameraFile) -> Bool {
        file === candidate && name == candidate.name && originalFilename == candidate.originalFilename &&
            size == candidate.fileSize && device === candidate.device &&
            related == candidate.relatedUUID && group == candidate.groupUUID
    }
    func matchesCurrent() -> Bool { matchesIdentity(file) }
}

// The SDK specifies main-thread device delegate callbacks. Native completion
// blocks are separately marshalled to main because their queues are unspecified.
extension IPhoneSource: @preconcurrency ICDeviceBrowserDelegate, @preconcurrency ICCameraDeviceDelegate {
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard self.browser === browser, let candidate = device as? ICCameraDevice,
              candidate.transportType == ICDeviceTransport.transportTypeUSB.rawValue,
              candidate.usbVendorID == 0x05ac else { return }
        if cameras.values.contains(where: { $0 === candidate }) {
            finishDiscovery()
            return
        }
        let persistent = candidate.persistentIDString ?? candidate.serialNumberString
        let id = (persistent?.isEmpty == false ? persistent! : UUID().uuidString)
        // If the system replaces a stale device wrapper for the same phone, reuse
        // the stable entry (and current selection) instead of duplicating it.
        let replacedKey = cameras.first(where: { $0.value.persistentIDString != nil && $0.value.persistentIDString == candidate.persistentIDString })?.key
        let key = replacedKey ?? id
        cameras[key] = candidate
        let entry = ConnectedPhone(id: key, name: candidate.name ?? "iPhone")
        if let index = devices.firstIndex(where: { $0.id == key }) { devices[index] = entry }
        else { devices.append(entry) }
        trace(.deviceDiscovered, device: candidate)
        finishDiscovery()
    }
    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        guard self.browser === browser else { return }
        disconnected(device)
    }
    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        trace(.openAcknowledgement, device: device as? ICCameraDevice, error: error)
        guard camera === device, let camera = device as? ICCameraDevice else { return }
        if closingSession {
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
        if closingSession {
            if error != nil { statusMessage = "设备关闭会话返回异常，已重置本地连接；点击“查找设备”可重新连接。" }
            finishClose(acknowledged: true)
        } else {
            camera?.delegate = nil
            invalidate("设备读取会话意外关闭，请重新扫描。")
            finishClose(acknowledged: true)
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
        guard camera === device, !closingSession, catalogCompletion != nil else { return }
        performCatalogAction(catalogOpenState.receivedCompleteCatalog(hasOpenSession: device.hasOpenSession,
            accessRestricted: device.isAccessRestrictedAppleDevice), device: device)
    }
    private var canWaitForCatalogAccess: Bool {
        catalogOpenState.isActive && catalogCompletion != nil && !catalogFrozen && !closingSession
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
        guard camera === device, !closingSession, let complete = catalogCompletion else { return }
        switch action {
        case .none: break
        case .requestOpen: device.requestOpenSession()
        case .ready: complete(.success(()))
        }
    }
    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        // A new object can appear while metadata is read (PTP materializes a
        // virtual asset or the user saves a photo). New items do not invalidate
        // existing file records, so finish the current scan snapshot instead of
        // discarding minutes of work. Only track the count for a non-blocking note.
        guard self.camera === camera, catalogFrozen, !closingSession, !items.isEmpty else { return }
        if let context = scanContext { context.addedItems += items.count }
    }
    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {
        guard self.camera === camera, catalogFrozen, !closingSession, !items.isEmpty else { return }
        if items.contains(where: { trackedObjectIDs.contains(ObjectIdentifier($0)) }) {
            invalidate("本次读取涉及的手机素材被移除，已停止扫描；未涉及的目录变化不影响结果。", notifyRevision: scanContext == nil)
        }
    }
    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {
        guard self.camera === camera, catalogFrozen, !closingSession, !items.isEmpty else { return }
        if items.contains(where: { trackedObjectIDs.contains(ObjectIdentifier($0)) }) {
            invalidate("本次读取涉及的手机素材文件名改变，已停止扫描，请重新扫描。", notifyRevision: scanContext == nil)
        }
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
    func cameraDevice(_ camera: ICCameraDevice, shouldGetThumbnailOf item: ICCameraItem) -> Bool { true }

    /// Reads only the small embedded/standard EXIF thumbnail over the existing
    /// session. Thumbnails never fail or invalidate a scan or archive, never
    /// run more than 2 at a time, and return nil immediately once session closes.
    func thumbnail(forAssetID assetID: String, maxPixelSize: Int = 160) async -> NSImage? {
        guard let file = assetPrimaryFiles[assetID] else { return nil }
        let size = max(32, min(1024, maxPixelSize))
        if thumbnailActive >= 2 {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                thumbnailWaiters.append(cont)
            }
        }
        thumbnailActive += 1
        defer {
            thumbnailActive -= 1
            if !thumbnailWaiters.isEmpty {
                let next = thumbnailWaiters.removeFirst()
                next.resume()
            }
        }
        guard !Task.isCancelled, !closingSession, file.device?.hasOpenSession == true else { return nil }
        let box = ThumbnailResumeBox()
        let data: Data? = await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
            let timer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { _ in
                box.resume(cont, value: nil)
            }
            box.setTimer(timer)
            file.requestThumbnailData(options: [ICCameraItemThumbnailOption.imageSourceThumbnailMaxPixelSize: NSNumber(value: size)]) { data, _ in
                DispatchQueue.main.async {
                    box.resume(cont, value: data)
                }
            }
        }
        guard let data, let image = NSImage(data: data) else { return nil }
        return image
    }
    func cameraDevice(_ camera: ICCameraDevice, shouldGetMetadataOf item: ICCameraItem) -> Bool {
        self.camera === camera && !closingSession && metadataFile === item
    }
}

#if DEBUG
@MainActor
extension IPhoneSource {
    func seedPreviewPhone(name: String) {
        devices = [ConnectedPhone(id: "preview-phone", name: name)]
        selectedDeviceID = "preview-phone"
        isReady = true
        isDiscovering = false
        statusMessage = "已连接 · 已信任"
    }
}
#endif
