import AppKit
import Combine
import Foundation
import TravelArchiveCore

/// Keeps an explicitly acquired folder scope alive for the current selection.
/// Open-panel grants and the direct-download build may not require an explicit
/// scope, so a false return is not itself a filesystem permission failure.
final class SelectedFolderAccess {
    private let url: URL
    private let acquired: Bool
    private let stopAccess: (URL) -> Void

    init(url: URL,
         startAccess: (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
         stopAccess: @escaping (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }) {
        self.url = url
        self.stopAccess = stopAccess
        acquired = startAccess(url)
    }

    deinit {
        if acquired { stopAccess(url) }
    }
}

/// Display-only data. Device items never pretend to have a local file URL or inode.
struct ArchivePreview {
    struct Issue: Identifiable {
        let id: String
        let name: String
        let location: String?
        let message: String
        let isBlocking: Bool
        let disposition: String
    }
    let fileCount: Int
    let assetCount: Int?
    let totalBytes: Int64
    let counts: [MediaKind: Int]
    let issues: [Issue]
    let outsideRangeCount: Int
    let canArchive: Bool
    let isDevice: Bool

    func count(_ kind: MediaKind) -> Int { counts[kind] ?? 0 }

    init(folder report: ScanReport) {
        fileCount = report.files.count
        assetCount = nil
        totalBytes = report.totalBytes
        counts = Dictionary(uniqueKeysWithValues: MediaKind.allCases.map { ($0, report.count($0)) })
        let paths = Set(report.files.map { $0.url.path })
        issues = report.issues.map {
            Issue(id: $0.id, name: $0.url.lastPathComponent, location: $0.url.path,
                  message: $0.message, isBlocking: $0.isBlocking,
                  disposition: $0.isBlocking ? "阻止归档" : (paths.contains($0.url.path) ? "已匹配 · 有提示" : "未纳入"))
        }
        outsideRangeCount = report.outsideRangeCount
        canArchive = report.canArchive
        isDevice = false
    }

    init(device report: DeviceScanReport, assets: [DeviceTravelAsset]) {
        fileCount = report.files.count
        let fileIDs = Set(report.files.map(\.id))
        let includedAssets = assets.filter { !fileIDs.isDisjoint(with: $0.fileIDs) }
        assetCount = includedAssets.count
        totalBytes = report.totalBytes
        counts = Dictionary(uniqueKeysWithValues: MediaKind.allCases.map { kind in
            (kind, includedAssets.filter { $0.kind == kind }.count)
        })
        issues = report.issues.map {
            Issue(id: $0.id, name: $0.name, location: report.deviceName,
                  message: $0.message, isBlocking: $0.isBlocking,
                  disposition: $0.isBlocking ? "阻止归档" : "提示")
        }
        outsideRangeCount = report.outsideRangeCount
        canArchive = report.canArchive
        isDevice = true
    }
}

/// Session-revealed folders from recently completed imports, shown in the
/// sidebar so a dismissed completion panel can still be reopened in Finder.
struct RecentImport: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let folderName: String
    let path: String
    let date: Date
}

@MainActor
final class AppModel: ObservableObject {
    enum Phase { case idle, scanning, ready, archiving, succeeded, failed, cancelled }
    enum SourceKind: String, CaseIterable, Identifiable {
        case folder, iphone
        var id: String { rawValue }
        var label: String { self == .folder ? "文件夹" : "iPhone（数据线）" }
    }
    private enum ArchivePlan: Sendable {
        case folder(ScanReport)
        case iphone(DeviceScanReport)
    }
    private enum ScanRequest: Sendable {
        case folder(ArchiveRequest)
        case iphone(DeviceArchiveRequest)
    }

    let phone = IPhoneSource()
    @Published var sourceKind: SourceKind = .folder {
        didSet {
            guard sourceKind != oldValue else { return }
            invalidatePreview()
            if sourceKind == .folder { phone.stop() }
        }
    }
    @Published var travelName = "" { didSet { if travelName != oldValue { invalidatePreview() } } }
    @Published var startDate = Date() { didSet { if startDate != oldValue { invalidatePreview() } } }
    @Published var endDate = Date() { didSet { if endDate != oldValue { invalidatePreview() } } }
    @Published var timeZoneIdentifier = TimeZone.current.identifier {
        didSet { if timeZoneIdentifier != oldValue { invalidatePreview() } }
    }
    @Published private(set) var livePhotoImportMode: LivePhotoImportMode = .complete
    @Published private(set) var sourceURL: URL?
    @Published private(set) var sourceInspection: FolderSourceInspection?
    @Published private(set) var archiveCopySpeedMBps: Double?
    @Published private(set) var archiveCopiedBytes: Int64 = 0
    @Published private(set) var archiveTotalCopyBytes: Int64 = 0
    @Published private(set) var destinationURL: URL?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var preview: ArchivePreview?
    @Published private(set) var scanProgress: ScanProgress?
    @Published private(set) var archiveProgress: ArchiveProgress?
    @Published private(set) var result: ArchiveResult?
    @Published private(set) var errorMessage: String?
    @Published private(set) var partialTargetURL: URL?
    @Published private(set) var completedFiles = 0
    @Published private(set) var isCancelling = false
    @Published private(set) var locationGroups: [DevicePlaceGroup] = []
    @Published private(set) var selectedGroupIDs = Set<String>()
    @Published private(set) var selectedUnknownAssetIDs = Set<String>()
    @Published private(set) var excludedKnownAssetIDs = Set<String>()
    @Published private(set) var resumeStatus: ArchiveResumeStatus?
    @Published private(set) var keptResume = false
    @Published private(set) var recentImports: [RecentImport] = []

    private static let recentImportsKey = "recentImports.v1"
#if DEBUG
    var debugThumbnailProvider: ((String) -> NSImage?)?
#endif

    private var plan: ArchivePlan?
    private var fullDeviceReport: DeviceScanReport?
    private var task: Task<Void, Never>?
    private var operationID = UUID()
    private var destinationValidated = false
    private var interruptedReason: String?
    private var phonePlanDeviceID: String?
    private var phonePlanCatalogRevision: Int?
    private var observers = Set<AnyCancellable>()
    private var sourceFolderAccess: SelectedFolderAccess?
    private var destinationFolderAccess: SelectedFolderAccess?
    private var thumbnailCache: [String: NSImage] = [:]

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.recentImportsKey),
           let saved = try? JSONDecoder().decode([RecentImport].self, from: data) {
            recentImports = Array(saved.prefix(6))
        }
        phone.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &observers)
        phone.$selectedDeviceID.removeDuplicates().dropFirst().sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.phoneCatalogChanged() }
        }.store(in: &observers)
        phone.$catalogRevision.removeDuplicates().dropFirst().sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.phoneCatalogChanged() }
        }.store(in: &observers)
    }

    var isBusy: Bool { phase == .scanning || phase == .archiving }
    var canChangeLivePhotoImportMode: Bool {
        !isBusy && (!hasDeviceSelection || phase == .ready)
    }
    var folderName: String {
        let name = travelName.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(CaptureDay(date: startDate))_\(name.isEmpty ? "旅行名称" : name)"
    }
    var targetURL: URL? { destinationURL?.appendingPathComponent(folderName, isDirectory: true) }
    var resultURL: URL? { result?.targetURL ?? partialTargetURL }
    var canScan: Bool { !isBusy && (try? makeRequest()) != nil }
    var canArchive: Bool {
        phase == .ready && destinationValidated && plan != nil && preview?.canArchive == true
            && (sourceKind == .folder || (phonePlanIsCurrent && phone.isReady && !phone.isDiscovering))
    }
    private var phonePlanIsCurrent: Bool {
        phonePlanDeviceID != nil && phonePlanDeviceID == phone.selectedDeviceID
            && phonePlanCatalogRevision == phone.catalogRevision
    }
    var hasDeviceSelection: Bool { fullDeviceReport != nil && sourceKind == .iphone }
    var matchedAssetCount: Int { locationGroups.reduce(0) { $0 + $1.assets.count } }
    var selectedAssetCount: Int { selectedAssets.count }
    var hasPlaceSelection: Bool { !selectedAssets.isEmpty }
    var capturedHereCount: Int {
        locationGroups.reduce(0) { $0 + $1.assets.filter { $0.origin.verdict == .capturedHere }.count }
    }
    var inferredPlaceCount: Int {
        locationGroups.reduce(0) { $0 + $1.assets.filter(\.placeIsInferred).count }
    }
    var blockingIssueCount: Int {
        (preview?.issues ?? []).filter(\.isBlocking).count
    }
    /// Short human-readable explanation shown next to a disabled Import button so
    /// the user never wonders why importing is unavailable.
    var importBlockedReason: String? {
        guard !isBusy else { return nil }
        guard phase == .ready else { return nil }
        if sourceKind == .iphone, !hasPlaceSelection {
            return "先在左侧勾选城市或素材"
        }
        if (preview?.fileCount ?? 0) == 0 {
            return "当前选择没有可导入的文件"
        }
        if plan == nil || !destinationValidated {
            return "保存位置不可用，请查看右侧提示"
        }
        if preview?.canArchive != true {
            return blockingIssueCount > 0 ? "有 \(blockingIssueCount) 个问题阻止导入，见右侧提示" : "暂时不能导入，请查看右侧提示"
        }
        if sourceKind == .iphone && !phonePlanIsCurrent {
            return "设备连接已变化，请重新扫描"
        }
        if sourceKind == .iphone && (!phone.isReady || phone.isDiscovering) {
            return phone.isDiscovering ? "正在查找设备，请稍候" : "手机连接已断开，请重新扫描"
        }
        return nil
    }
    var needsReviewCount: Int {
        locationGroups.reduce(0) { $0 + $1.assets.filter { $0.origin.verdict == .needsReview }.count }
    }
    var excludedCount: Int {
        locationGroups.reduce(0) { $0 + $1.assets.filter { $0.origin.verdict == .excluded }.count }
    }
    private var selectedAssets: [DeviceTravelAsset] {
        locationGroups.flatMap { group in
            group.isUnknown
                ? group.assets.filter { selectedUnknownAssetIDs.contains($0.id) }
                : (selectedGroupIDs.contains(group.id) ? group.assets.filter { !excludedKnownAssetIDs.contains($0.id) } : [])
        }
    }
    var inputHint: String {
        if hasDeviceSelection {
            return "直接在左侧勾选城市卡片即可选择整城素材（无需展开）；没有定位的照片会参考前后有定位素材的拍摄时间归入城市，标有“按时间推断”。"
        }
        do { _ = try makeRequest(); return "准备好后，扫描所选日期内的素材。" }
        catch { return error.localizedDescription }
    }
    var statusLabel: String {
        if isCancelling { return "正在取消…" }
        switch phase {
        case .idle: return "等待扫描"
        case .scanning: return "扫描中"
        case .ready:
            if hasDeviceSelection && matchedAssetCount > 0 && !hasPlaceSelection { return "请勾选城市" }
            return preview?.fileCount == 0 ? "没有可归档素材" : (canArchive ? "待确认" : "请检查提示")
        case .archiving: return archiveProgress?.stage == .verifying ? "校验中" : (sourceKind == .iphone ? "导入中" : "复制中")
        case .succeeded: return "归档完成"
        case .failed: return preview == nil ? "扫描未完成" : "归档未完成"
        case .cancelled: return "已取消"
        }
    }

    func findPhones() {
        guard !isBusy else { return }
        // Retire the old plan before discovery publishes a new generation.
        // Otherwise its delayed observer would cancel the new discovery.
        invalidatePreview()
        phone.start()
    }

    func setLivePhotoImportMode(_ mode: LivePhotoImportMode) {
        guard canChangeLivePhotoImportMode, mode != livePhotoImportMode else { return }
        livePhotoImportMode = mode
        // The full scan and place choices stay intact. Changing how a Live
        // Photo is copied only rebuilds the local archive plan.
        if phase == .ready, sourceKind == .iphone { updateDeviceSelection() }
    }

    func selectLocation(_ groupID: String, selected: Bool) {
        guard !isBusy, phase == .ready,
              let group = locationGroups.first(where: { $0.id == groupID && !$0.isUnknown }) else { return }
        excludedKnownAssetIDs.subtract(group.assets.map(\.id))
        if selected { selectedGroupIDs.insert(groupID) } else { selectedGroupIDs.remove(groupID) }
        updateDeviceSelection()
    }

    func isAssetSelected(_ assetID: String, in group: DevicePlaceGroup) -> Bool {
        group.isUnknown ? selectedUnknownAssetIDs.contains(assetID)
            : selectedGroupIDs.contains(group.id) && !excludedKnownAssetIDs.contains(assetID)
    }

    func selectedCount(in group: DevicePlaceGroup) -> Int {
        group.assets.filter { isAssetSelected($0.id, in: group) }.count
    }

    func selectKnownAsset(_ assetID: String, in groupID: String, selected: Bool) {
        guard !isBusy, phase == .ready,
              let group = locationGroups.first(where: { $0.id == groupID && !$0.isUnknown }),
              group.assets.contains(where: { $0.id == assetID }) else { return }
        if selected {
            if selectedGroupIDs.insert(groupID).inserted {
                excludedKnownAssetIDs.formUnion(group.assets.map(\.id))
            }
            excludedKnownAssetIDs.remove(assetID)
        } else if selectedGroupIDs.contains(groupID) {
            excludedKnownAssetIDs.insert(assetID)
            if group.assets.allSatisfy({ excludedKnownAssetIDs.contains($0.id) }) {
                selectedGroupIDs.remove(groupID)
                excludedKnownAssetIDs.subtract(group.assets.map(\.id))
            }
        }
        updateDeviceSelection()
    }

    func selectUnknownAsset(_ assetID: String, selected: Bool) {
        guard !isBusy, phase == .ready,
              locationGroups.contains(where: { $0.isUnknown && $0.assets.contains(where: { $0.id == assetID }) }) else { return }
        if selected { selectedUnknownAssetIDs.insert(assetID) } else { selectedUnknownAssetIDs.remove(assetID) }
        updateDeviceSelection()
    }

    func selectUnknownGroup(_ groupID: String, selected: Bool) {
        guard !isBusy, phase == .ready,
              let group = locationGroups.first(where: { $0.id == groupID && $0.isUnknown }) else { return }
        let ids = Set(group.assets.map(\.id))
        if selected { selectedUnknownAssetIDs.formUnion(ids) } else { selectedUnknownAssetIDs.subtract(ids) }
        updateDeviceSelection()
    }

    /// Toggles all non-unknown cities at once; unknown group keeps its own explicit choice.
    func setAllKnownGroupsSelected(_ selected: Bool) {
        guard !isBusy, phase == .ready else { return }
        let known = locationGroups.filter { !$0.isUnknown }
        if selected {
            for group in known {
                selectedGroupIDs.insert(group.id)
                excludedKnownAssetIDs.subtract(group.assets.map(\.id))
            }
        } else {
            selectedGroupIDs.subtract(known.map(\.id))
            excludedKnownAssetIDs = []
        }
        updateDeviceSelection()
    }

    /// Card checkbox semantics: select/deselect ONLY the assets in this group
    /// judged as captured by this phone ("本机拍摄"), never silently pulling in
    /// excluded downloads or needs-review items. Tapping again deselects them.
    func toggleGroupCapturedHere(_ groupID: String) {
        guard !isBusy, phase == .ready, let group = locationGroups.first(where: { $0.id == groupID }) else { return }
        let captured = Set(group.assets.filter { $0.origin.verdict == .capturedHere }.map(\.id))
        guard !captured.isEmpty else { return }
        let allGroupIDs = Set(group.assets.map(\.id))
        let current = Set(allGroupIDs.filter { isAssetSelected($0, in: group) })
        let next: Set<String> = current == captured ? [] : captured
        if group.isUnknown {
            selectedUnknownAssetIDs.subtract(allGroupIDs)
            selectedUnknownAssetIDs.formUnion(next)
        } else if next.isEmpty {
            selectedGroupIDs.remove(group.id)
            excludedKnownAssetIDs.subtract(allGroupIDs)
        } else {
            selectedGroupIDs.insert(group.id)
            excludedKnownAssetIDs.subtract(allGroupIDs)
            excludedKnownAssetIDs.formUnion(allGroupIDs.subtracting(next))
        }
        updateDeviceSelection()
    }

    /// Explicit whole-group toggle (includes excluded and needs-review items).
    func toggleAllInGroup(_ groupID: String) {
        guard !isBusy, phase == .ready, let group = locationGroups.first(where: { $0.id == groupID }) else { return }
        let allSelected = !group.assets.isEmpty && selectedCount(in: group) == group.assets.count
        if group.isUnknown { selectUnknownGroup(group.id, selected: !allSelected) }
        else { selectLocation(group.id, selected: !allSelected) }
    }

    /// Cached small preview thumbnails from the connected phone. Cached images
    /// are always returned; fresh USB fetches pause while a task is busy so
    /// copying never competes with thumbnail requests.
    func thumbnail(forAssetID assetID: String, maxPixelSize: Int = 160) async -> NSImage? {
        #if DEBUG
        if let debugThumbnailProvider { return debugThumbnailProvider(assetID) }
        #endif
        let bucket = maxPixelSize > 200 ? 480 : 160
        let key = "\(assetID):\(bucket)"
        if let cached = thumbnailCache[key] { return cached }
        guard phase == .ready, !isBusy, sourceKind == .iphone else { return nil }
        guard let image = await phone.thumbnail(forAssetID: assetID, maxPixelSize: bucket) else { return nil }
        if phase == .ready { thumbnailCache[key] = image }
        return image
    }

    /// Replaces selection with all assets judged captured by this phone across
    /// every group (including unknown location when its camera info matches).
    func selectAllCapturedHere() {
        guard !isBusy, phase == .ready else { return }
        selectedGroupIDs = []
        selectedUnknownAssetIDs = []
        excludedKnownAssetIDs = []
        for group in locationGroups {
            let ids = Set(group.assets.filter { $0.origin.verdict == .capturedHere }.map(\.id))
            guard !ids.isEmpty else { continue }
            if group.isUnknown {
                selectedUnknownAssetIDs.formUnion(ids)
            } else {
                selectedGroupIDs.insert(group.id)
                excludedKnownAssetIDs.formUnion(Set(group.assets.map(\.id)).subtracting(ids))
            }
        }
        updateDeviceSelection()
    }

    /// Clears only the checkboxes. Keeps the scan result and device session open
    /// so the user can immediately pick again without rescanning or reconnecting.
    func clearSelection() {
        guard !isBusy, phase == .ready else { return }
        selectedGroupIDs = []
        selectedUnknownAssetIDs = []
        excludedKnownAssetIDs = []
        updateDeviceSelection()
    }

    func capturedHereCount(in group: DevicePlaceGroup) -> Int {
        group.assets.filter { $0.origin.verdict == .capturedHere }.count
    }

    func originSummary(in group: DevicePlaceGroup) -> String {
        let captured = group.assets.filter { $0.origin.verdict == .capturedHere }.count
        let review = group.assets.filter { $0.origin.verdict == .needsReview }.count
        let excluded = group.assets.filter { $0.origin.verdict == .excluded }.count
        var parts: [String] = []
        if captured > 0 { parts.append("本机拍摄 \(captured)") }
        if review > 0 { parts.append("待确认 \(review)") }
        if excluded > 0 { parts.append("已排除 \(excluded)") }
        return parts.isEmpty ? "没有素材" : parts.joined(separator: " · ")
    }

    /// One-click selection of assets that public metadata traces to the
    /// dominant camera device. Suggestions remain reversible per item.
    func selectCapturedHere(in groupID: String) {
        guard !isBusy, phase == .ready, let group = locationGroups.first(where: { $0.id == groupID }) else { return }
        let captured = group.assets.filter { $0.origin.verdict == .capturedHere }.map(\.id)
        guard !captured.isEmpty else { return }
        if group.isUnknown {
            let groupIDs = Set(group.assets.map(\.id))
            selectedUnknownAssetIDs.subtract(groupIDs)
            selectedUnknownAssetIDs.formUnion(captured)
        } else {
            selectedGroupIDs.insert(groupID)
            excludedKnownAssetIDs = Set(group.assets.map(\.id)).subtracting(captured)
        }
        updateDeviceSelection()
    }

    func chooseFolder(isSource: Bool) {
        guard !isBusy else { return }
        let panel = NSOpenPanel()
        panel.title = isSource ? "选择素材来源" : "选择保存位置"
        panel.message = isSource ? "请选择包含照片、视频和音频的素材文件夹。" : "请选择保存位置，开始归档后会在其中创建旅行文件夹。"
        panel.prompt = "选择文件夹"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = true
        // Open the parent of the current source (e.g. /Volumes) rather than
        // inside a specific card, so sibling camera volumes stay visible.
        panel.directoryURL = isSource
            ? (sourceURL?.deletingLastPathComponent() ?? URL(fileURLWithPath: "/Volumes"))
            : destinationURL
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setFolder(url, isSource: isSource)
    }

    @MainActor
    private func applySourceInspection(_ result: FolderSourceInspection, for url: URL) {
        guard sourceURL == url else { return }
        sourceInspection = result
    }

    func setFolder(_ url: URL, isSource: Bool) {
        guard !isBusy else { return }
        // Acquire the new selection before releasing the old one. Keep both
        // roots available through scan, preview, import, and result inspection.
        // Selections are session-only; no persistent bookmarks are needed.
        let access = SelectedFolderAccess(url: url)
        if isSource {
            sourceFolderAccess = access
            sourceURL = url
            sourceInspection = nil
            let target = url
            Task.detached(priority: .userInitiated) { [weak self] in
                let result = FolderSourceInspector.inspect(source: target)
                await self?.applySourceInspection(result, for: target)
            }
        } else {
            destinationFolderAccess = access
            destinationURL = url
        }
        invalidatePreview()
    }

    func scan() {
        guard !isBusy else { return }
        let request: ScanRequest
        do { request = try makeRequest() }
        catch { errorMessage = error.localizedDescription; return }
        resetOutcome()
        preview = nil
        plan = nil
        clearDeviceSelection()
        destinationValidated = false
        if sourceKind == .iphone {
            phonePlanDeviceID = phone.selectedDeviceID
            phonePlanCatalogRevision = phone.catalogRevision
        }
        phase = .scanning
        let id = UUID()
        operationID = id
        let progress = scanProgressHandler(id: id)
        let phoneSource = phone
        task = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                try Task.checkCancellation()
                switch request {
                case .folder(let request):
                    try ArchiveEngine.validateDestination(for: request)
                    let report = try await MediaScanner.scan(request: request, progress: progress)
                    try Task.checkCancellation()
                    var destinationError: String?
                    do { try ArchiveEngine.validateDestination(for: request, requiredBytes: report.totalBytes) }
                    catch { destinationError = error.localizedDescription }
                    try Task.checkCancellation()
                    await self.finishScan(.folder(report), destinationError: destinationError, id: id)
                case .iphone(let request):
                    try DeviceArchiveEngine.validateDestination(for: request)
                    let report = try await phoneSource.scan(request: request, progress: progress)
                    try Task.checkCancellation()
                    await self.finishScan(.iphone(report), destinationError: nil, id: id)
                }
            } catch {
                await self.finishFailure(error, cancelled: Task.isCancelled || error is CancellationError, wasScanning: true, id: id)
            }
        }
    }

    func archive() {
        guard canArchive, let plan else { return }
        resetOutcome()
        phase = .archiving
        let id = UUID()
        operationID = id
        let progress = archiveProgressHandler(id: id)
        let phoneSource = phone
        task = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                try Task.checkCancellation()
                let result: ArchiveResult
                switch plan {
                case .folder(let report):
                    try ArchiveEngine.validateDestination(for: report.request, requiredBytes: report.totalBytes)
                    result = try await ArchiveEngine.archive(report: report, progress: progress)
                case .iphone(let report):
                    try DeviceArchiveEngine.validateDestination(for: report.request, requiredBytes: report.totalBytes)
                    try await phoneSource.prepare(report: report)
                    result = try await DeviceArchiveEngine.archive(report: report, read: { item, offset, length in
                        try await phoneSource.read(item: item, offset: offset, length: length, deviceID: report.deviceID)
                    }, validate: {
                        try await phoneSource.validate(deviceID: report.deviceID)
                    }, progress: progress)
                }
                if case .iphone = plan {
                    await self.retirePhonePlan(id: id)
                    await phoneSource.finishAccess()
                }
                // A returned result means all files were committed and verified.
                await self.finishArchive(result, id: id)
            } catch {
                if case .iphone = plan {
                    await self.retirePhonePlan(id: id)
                    await phoneSource.finishAccess()
                }
                await self.finishFailure(error, cancelled: Task.isCancelled || error is CancellationError, wasScanning: false, id: id)
            }
        }
    }

    func cancel() {
        if phase == .ready, hasDeviceSelection {
            invalidatePreview()
            phase = .cancelled
            errorMessage = "已取消本次选择。设备读取结束后，可重新扫描。"
            return
        }
        guard isBusy, !isCancelling else { return }
        isCancelling = true
        task?.cancel()
        if sourceKind == .iphone { phone.cancelPendingReads() }
    }

    func openResult() {
        guard let url = resultURL else { return }
        if !NSWorkspace.shared.open(url) { errorMessage = "无法打开结果文件夹，请检查保存设备是否仍连接。" }
    }

    /// Discards only the retained journal and unfinished temp files. Files
    /// already verified and placed in the travel folder are kept.
    func discardResume() {
        guard !isBusy else { return }
        do {
            switch plan {
            case .folder(let report):
                try ArchiveEngine.discardResume(for: report.request)
            case .iphone(let report):
                try DeviceArchiveEngine.discardResume(for: report)
            case .none:
                return
            }
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        invalidatePreview()
        errorMessage = "已放弃断点，未完成的临时文件已清理；已校验完成的文件仍保留在旅行文件夹。请重新扫描。"
    }

    func confirmCloseWhileBusy() {
        guard isBusy else { return }
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = isCancelling ? "正在安全停止任务" : "当前任务尚未完成"
        alert.informativeText = isCancelling
            ? "请等待取消完成后再关闭窗口。原素材保持不变。"
            : "可以继续等待，或取消当前任务。取消完成后可关闭窗口；已复制并校验的文件会保留。"
        alert.addButton(withTitle: "继续等待")
        if !isCancelling { alert.addButton(withTitle: "取消当前任务") }
        if alert.runModal() == .alertSecondButtonReturn { cancel() }
    }

    private func makeRequest() throws -> ScanRequest {
        guard !travelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ArchiveError.invalid("请填写旅行名称。")
        }
        guard CaptureDay(date: startDate) <= CaptureDay(date: endDate) else {
            throw ArchiveError.invalid("结束日期不能早于开始日期。")
        }
        guard let destinationURL else { throw ArchiveError.invalid("请选择归档保存位置。") }
        switch sourceKind {
        case .folder:
            guard let sourceURL else { throw ArchiveError.invalid("请选择素材来源文件夹。") }
            let request = ArchiveRequest(name: travelName, start: CaptureDay(date: startDate), end: CaptureDay(date: endDate), source: sourceURL, destination: destinationURL)
            try request.validateBasics()
            return .folder(request)
        case .iphone:
            guard phone.selectedDeviceID != nil, phone.isReady, !phone.isDiscovering else {
                throw ArchiveError.invalid("请用数据线连接 iPhone，解锁并信任此 Mac，然后查找并选择设备。")
            }
            let request = DeviceArchiveRequest(name: travelName, start: CaptureDay(date: startDate), end: CaptureDay(date: endDate), destination: destinationURL, timeZoneIdentifier: timeZoneIdentifier)
            try request.validateBasics()
            return .iphone(request)
        }
    }

    private func phoneCatalogChanged() {
        guard sourceKind == .iphone else { return }
        // Both device identity and the catalog generation bind this plan to
        // the open session. Delayed observer delivery must not retire a newer scan.
        guard phonePlanDeviceID != nil, !phonePlanIsCurrent else { return }
        if isBusy {
            // Cancelling our own device reads also retires the session and emits
            // a catalog revision. Do not turn a user cancellation into a failure.
            guard !isCancelling else { return }
            interruptedReason = "iPhone 连接或素材列表已改变，本次任务已停止。请保持解锁连接并重新扫描。"
            cancel()
        } else {
            invalidatePreview()
            errorMessage = "iPhone 连接或素材列表已改变。请保持解锁连接，查找设备后重新扫描。"
        }
    }

    /// Returns from a finished scan preview to the editable trip form without
    /// marking the previous scan as cancelled or showing an error banner.
    func resetForNewSettings() {
        guard !isBusy else { return }
        invalidatePreview()
    }

    private func invalidatePreview() {
        guard !isBusy else { return }
        let hadDeviceSession = phonePlanDeviceID != nil && phase == .ready
        operationID = UUID()
        preview = nil
        plan = nil
        clearDeviceSelection()
        phonePlanDeviceID = nil
        phonePlanCatalogRevision = nil
        destinationValidated = false
        resetOutcome()
        phase = .idle
        if hadDeviceSession { phone.cancelPendingReads() }
    }

    private func clearDeviceSelection() {
        thumbnailCache = [:]
        fullDeviceReport = nil
        locationGroups = []
        selectedGroupIDs = []
        selectedUnknownAssetIDs = []
        excludedKnownAssetIDs = []
    }

    private func retirePhonePlan(id: UUID) {
        guard operationID == id else { return }
        // The engine has completed or failed. Session-close notifications must
        // not cancel a completed operation or erase its verified result.
        phonePlanDeviceID = nil
        phonePlanCatalogRevision = nil
    }

    private func updateDeviceSelection() {
        guard let fullDeviceReport else { return }
        destinationValidated = false
        errorMessage = nil
        preview = nil
        plan = nil
        do {
            let selectedReport = try DevicePlaceSelection.report(
                from: fullDeviceReport, groups: locationGroups,
                selectedGroupIDs: selectedGroupIDs, selectedUnknownAssetIDs: selectedUnknownAssetIDs,
                livePhotoImportMode: livePhotoImportMode, excludedKnownAssetIDs: excludedKnownAssetIDs)
            plan = .iphone(selectedReport)
            preview = ArchivePreview(device: selectedReport, assets: selectedAssets)
            try DeviceArchiveEngine.validateDestination(for: selectedReport.request, requiredBytes: selectedReport.totalBytes)
            destinationValidated = true
            resumeStatus = DeviceArchiveEngine.resumeStatus(for: selectedReport)
        } catch {
            errorMessage = error.localizedDescription
            // Never leave an earlier selection eligible for import after a
            // filtering or destination validation failure.
            plan = nil
            resumeStatus = nil
        }
    }

    private func resetOutcome() {
        scanProgress = nil
        archiveProgress = nil
        result = nil
        errorMessage = nil
        partialTargetURL = nil
        completedFiles = 0
        isCancelling = false
        interruptedReason = nil
        resumeStatus = nil
        keptResume = false
        archiveCopySpeedMBps = nil
        archiveCopiedBytes = 0
        archiveTotalCopyBytes = 0
        lastSpeedSampleTime = nil
        lastSpeedSampleBytes = nil
    }

    private func finishScan(_ plan: ArchivePlan, destinationError: String?, id: UUID) {
        guard operationID == id else { return }
        if case .iphone = plan, !phonePlanIsCurrent, !isCancelling {
            interruptedReason = "iPhone 连接或素材列表已改变，请重新扫描。"
        }
        if interruptedReason != nil || isCancelling {
            finishFailure(CancellationError(), cancelled: true, wasScanning: true, id: id)
            return
        }
        phase = .ready
        switch plan {
        case .folder(let report):
            self.plan = plan
            preview = ArchivePreview(folder: report)
            destinationValidated = destinationError == nil
            errorMessage = destinationError
            resumeStatus = destinationError == nil ? ArchiveEngine.resumeStatus(for: report) : nil
        case .iphone(let report):
            fullDeviceReport = report
            locationGroups = phone.locationGroups
            selectedGroupIDs = []
            selectedUnknownAssetIDs = []
            excludedKnownAssetIDs = []
            updateDeviceSelection()
        }
        isCancelling = false
        task = nil
    }

    private func finishArchive(_ result: ArchiveResult, id: UUID) {
        guard operationID == id else { return }
        self.result = result
        completedFiles = result.fileCount
        phase = .succeeded
        let entry = RecentImport(id: UUID(), folderName: result.targetURL.lastPathComponent,
                                 path: result.targetURL.path, date: Date())
        recentImports = Array(([entry] + recentImports.filter { $0.path != entry.path }).prefix(6))
        if let data = try? JSONEncoder().encode(recentImports) {
            UserDefaults.standard.set(data, forKey: Self.recentImportsKey)
        }
        destinationValidated = false
        isCancelling = false
        task = nil
    }

    private func finishFailure(_ error: Error, cancelled: Bool, wasScanning: Bool, id: UUID) {
        guard operationID == id else { return }
        if let failure = error as? ArchiveFailure {
            completedFiles = failure.completedFiles
            partialTargetURL = failure.targetURL
            if !wasScanning { keptResume = true }
        }
        resumeStatus = nil
        errorMessage = interruptedReason ?? (cancelled
            ? (wasScanning ? "扫描已取消，尚未创建旅行文件夹。" : "归档已取消。已复制并校验 \(completedFiles) 个文件；其余素材尚未归档。")
            : error.localizedDescription)
        phase = cancelled && interruptedReason == nil ? .cancelled : .failed
        destinationValidated = false
        isCancelling = false
        task = nil
    }

    private func scanProgressHandler(id: UUID) -> @Sendable (ScanProgress) -> Void {
        let throttle = ProgressThrottle()
        return { [self] value in
            guard throttle.shouldEmit() else { return }
            Task { @MainActor [self] in
                guard self.operationID == id, self.phase == .scanning else { return }
                self.scanProgress = value
            }
        }
    }

    private func archiveProgressHandler(id: UUID) -> @Sendable (ArchiveProgress) -> Void {
        let throttle = ProgressThrottle()
        return { [self] value in
            guard throttle.shouldEmit(key: value.stage.rawValue) else { return }
            Task { @MainActor [self] in
                guard self.operationID == id, self.phase == .archiving else { return }
                self.archiveProgress = value
                self.completedFiles = value.completedFiles
                let totalCopy = max(value.totalBytes / 2, 1)
                self.archiveTotalCopyBytes = totalCopy
                let copied = value.stage == .copying ? min(value.completedBytes, totalCopy) : totalCopy
                self.archiveCopiedBytes = copied
                let now = ProcessInfo.processInfo.systemUptime
                if value.stage == .copying, copied > 0 {
                    if let lastTime = self.lastSpeedSampleTime, let lastBytes = self.lastSpeedSampleBytes,
                       now - lastTime >= 1.5 {
                        let dt = now - lastTime
                        let instant = Double(max(0, copied - lastBytes)) / dt / 1_048_576
                        self.archiveCopySpeedMBps = self.archiveCopySpeedMBps.map { $0 * 0.6 + instant * 0.4 } ?? instant
                        self.lastSpeedSampleTime = now
                        self.lastSpeedSampleBytes = copied
                    } else if self.lastSpeedSampleTime == nil {
                        self.lastSpeedSampleTime = now
                        self.lastSpeedSampleBytes = copied
                    }
                } else if value.stage == .verifying {
                    self.archiveCopySpeedMBps = nil
                }
            }
        }
    }

    private var lastSpeedSampleTime: TimeInterval?
    private var lastSpeedSampleBytes: Int64?
}

#if DEBUG
@MainActor
extension AppModel {
    /// Seeds a realistic scanned iPhone selection for Xcode previews and local
    /// UI rendering. Compiled out of release builds.
    func seedPreviewDeviceSelection(groups: [DevicePlaceGroup], selectedGroupIDs: Set<String>,
                                    selectedUnknownAssetIDs: Set<String>,
                                    excludedKnownAssetIDs: Set<String>, destination: URL,
                                    startDate: Date, endDate: Date) throws {
        self.sourceKind = .iphone
        self.startDate = startDate
        self.endDate = endDate
        self.timeZoneIdentifier = "Asia/Tokyo"
        self.travelName = "关西红叶五日"
        self.destinationURL = destination
        self.locationGroups = groups
        self.selectedGroupIDs = selectedGroupIDs
        self.selectedUnknownAssetIDs = selectedUnknownAssetIDs
        self.excludedKnownAssetIDs = excludedKnownAssetIDs
        let allIDs = Set(groups.filter { !$0.isUnknown }.map(\.id))
        let allUnknownIDs = Set(groups.filter(\.isUnknown).flatMap { $0.assets.map(\.id) })
        let request = DeviceArchiveRequest(name: travelName, start: CaptureDay(date: startDate),
                                           end: CaptureDay(date: endDate), destination: destination,
                                           timeZoneIdentifier: timeZoneIdentifier)
        var items: [DeviceMediaItem] = []
        for asset in groups.flatMap(\.assets) {
            let companionSet = asset.fileIDs.count == 2 ? Set(asset.fileIDs) : []
            for fid in asset.fileIDs {
                let isCompanionVideo = asset.fileIDs.count == 2 && fid != asset.fileIDs[0]
                let kind: MediaKind = isCompanionVideo ? .video : asset.kind
                let size: Int64 = kind == .photo ? 12_000_000 : (isCompanionVideo ? 9_000_000 : 150_000_000)
                items.append(DeviceMediaItem(id: fid, name: isCompanionVideo ? "\(asset.id)-LIVP.MOV" : asset.name,
                                             kind: kind, size: size, captureDay: asset.captureDay,
                                             dateBasis: "EXIF", companionIDs: Array(companionSet.subtracting([fid]))))
            }
        }
        let base = DeviceScanReport(request: request, deviceID: "preview", deviceName: "iPhone 18 Pro Max",
                                    files: items, issues: [], outsideRangeCount: 0, ignoredCount: 0)
        fullDeviceReport = try DevicePlaceSelection.report(
            from: base, groups: groups, selectedGroupIDs: allIDs,
            selectedUnknownAssetIDs: allUnknownIDs, livePhotoImportMode: .complete,
            excludedKnownAssetIDs: [])
        plan = nil
        preview = nil
        updateDeviceSelection()
        phonePlanDeviceID = phone.selectedDeviceID
        phonePlanCatalogRevision = phone.catalogRevision
        phase = .ready
    }

    /// Seeds archive progress/completion states for modal previews.
    func seedPreviewArchiveState(phase newPhase: Phase, progress: ArchiveProgress?, result: ArchiveResult?,
                                 copiedBytes: Int64? = nil, totalCopyBytes: Int64? = nil) {
        phase = newPhase
        archiveProgress = progress
        self.result = result
        if let p = progress {
            archiveTotalCopyBytes = max(p.totalBytes / 2, 1)
            archiveCopiedBytes = min(p.completedBytes, archiveTotalCopyBytes)
            archiveCopySpeedMBps = p.stage == .copying ? 31.4 : nil
            completedFiles = p.completedFiles
        }
        if let copiedBytes { archiveCopiedBytes = copiedBytes }
        if let totalCopyBytes { archiveTotalCopyBytes = totalCopyBytes }
        if let r = result { completedFiles = r.fileCount }
    }
}
#endif

private final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var lastTime = 0.0
    private var lastKey = ""
    func shouldEmit(key: String = "") -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let time = ProcessInfo.processInfo.systemUptime
        guard time - lastTime >= 0.08 || key != lastKey else { return false }
        lastTime = time
        lastKey = key
        return true
    }
}
