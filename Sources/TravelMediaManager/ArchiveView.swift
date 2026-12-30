import AppKit
import SwiftUI
import TravelArchiveCore

struct ArchiveView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var phone: IPhoneSource
    @State private var cityFilter = ""
    @State private var detailGroupID: String?
    @State private var focusedAssetID: String?
    @State private var detailSortByTime = false
    @State private var showInfoIssues = false
    @State private var showAllBlockingIssues = false
    @State private var showPrivacyHelp = false
    @State private var showOutcomeModal = false
    @State private var outcomeIsSuccess = false
    @State private var archiveStartedAt: Date?
    @State private var archiveElapsed: TimeInterval = 0

    init(model: AppModel, initialDetailGroupID: String? = nil, initialFocusedAssetID: String? = nil,
         initialArchiveElapsed: TimeInterval = 0, initialShowOutcomeModal: Bool = false) {
        self.model = model
        self.phone = model.phone
        _detailGroupID = State(initialValue: initialDetailGroupID)
        _focusedAssetID = State(initialValue: initialFocusedAssetID)
        _archiveElapsed = State(initialValue: initialArchiveElapsed)
        _outcomeIsSuccess = State(initialValue: initialShowOutcomeModal)
        _showOutcomeModal = State(initialValue: initialShowOutcomeModal)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 208)
            Divider()
            if let group = detailGroup {
                cityListColumn(group)
                    .frame(width: 128)
                Divider()
            }
            centerArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            rightPanel
                .frame(width: 296)
        }
        .background(canvasColor)
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .toolbar {
            ToolbarItem(placement: .principal) {
                if model.hasDeviceSelection {
                    Button {
                        model.resetForNewSettings()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "iphone").font(.system(size: 11))
                            Text("\(model.travelName) · \(shortDayText(model.startDate)) – \(shortDayText(model.endDate))")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color(nsColor: .textBackgroundColor), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("返回修改旅行名称、日期或保存位置（需重新扫描）")
                    .disabled(model.isBusy)
                } else {
                    Picker("素材来源类型", selection: $model.sourceKind) {
                        Text("iPhone").tag(AppModel.SourceKind.iphone)
                        Text("文件夹").tag(AppModel.SourceKind.folder)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 196)
                    .disabled(model.isBusy)
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showPrivacyHelp = true } label: {
                    Image(systemName: "info.circle")
                }
                .help("扫描、定位与隐私说明")
                .popover(isPresented: $showPrivacyHelp, arrowEdge: .bottom) {
                    privacyHelpContent
                        .padding(16)
                        .frame(width: 380)
                }
                if model.hasDeviceSelection {
                    Button { model.resetForNewSettings() } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .help("修改旅行信息并重新扫描")
                    .disabled(model.isBusy)
                }
            }
        }
        .overlay {
            if model.isBusy {
                modalScrim { progressModalCard }
            } else if showOutcomeModal {
                modalScrim { outcomeModalCard }
            }
        }
        .onChange(of: model.phase) { oldPhase, newPhase in
            if newPhase == .archiving {
                archiveStartedAt = Date()
                showOutcomeModal = false
            } else if newPhase == .succeeded {
                archiveElapsed = archiveStartedAt.map { max(0, Date().timeIntervalSince($0)) } ?? 0
                outcomeIsSuccess = true
                showOutcomeModal = true
            } else if (newPhase == .failed || newPhase == .cancelled) && oldPhase == .archiving {
                archiveElapsed = archiveStartedAt.map { max(0, Date().timeIntervalSince($0)) } ?? 0
                outcomeIsSuccess = false
                showOutcomeModal = true
            }
            if model.phase != .ready, detailGroupID != nil {
                detailGroupID = nil
                focusedAssetID = nil
            }
        }
    }

    // MARK: - Layout & colors

    private var cardFill: Color {
Color(nsColor: .textBackgroundColor)
    }
    private var cardBorder: Color { Color(nsColor: .separatorColor).opacity(0.4) }
    private var canvasColor: Color {
        Self.dynamicColor(light: NSColor(red: 0.957, green: 0.96, blue: 0.965, alpha: 1.0),
                          dark: NSColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1.0))
    }
    private var sidebarColor: Color {
        Self.dynamicColor(light: NSColor(red: 0.925, green: 0.93, blue: 0.94, alpha: 1.0),
                          dark: NSColor(red: 0.15, green: 0.15, blue: 0.16, alpha: 1.0))
    }

    private static func dynamicColor(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil, dynamicProvider: { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }))
    }

    private var detailGroup: DevicePlaceGroup? {
        guard model.hasDeviceSelection, let detailGroupID else { return nil }
        return model.locationGroups.first { $0.id == detailGroupID }
    }

    private var focusedAssetContext: (group: DevicePlaceGroup, asset: DeviceTravelAsset)? {
        guard let focusedAssetID else { return nil }
        for group in model.locationGroups {
            if let asset = group.assets.first(where: { $0.id == focusedAssetID }) {
                return (group, asset)
            }
        }
        return nil
    }

    private func cardContainer<V: View>(padding: CGFloat = 18, @ViewBuilder content: () -> V) -> some View {
        content()
            .padding(padding)
            .background(cardFill, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(cardBorder))
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("导入步骤")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 8)

                stepRow(number: 1, title: "旅行信息", state: stepOneState) {
                    if model.hasDeviceSelection { model.resetForNewSettings() }
                }
                stepRow(number: 2, title: "选择素材", state: stepTwoState) {
                    detailGroupID = nil
                }
                stepRow(number: 3, title: "导入与校验", state: stepThreeState) { }
            }
            .disabled(model.isBusy)

            if model.hasDeviceSelection {
                Divider().padding(.horizontal, 8)
                VStack(alignment: .leading, spacing: 9) {
                    Text("本次旅行")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(model.travelName)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(2)
                    Text(tripDateRangeText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Text(timeZoneShortName)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Label(selectedPhoneName, systemImage: "iphone")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Label(model.destinationURL?.lastPathComponent ?? "未选择保存位置", systemImage: "externaldrive")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.horizontal, 8)
            }

            Spacer(minLength: 12)

            if model.hasDeviceSelection {
                originLegend
            } else {
                recentImportsSection
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 18)
        .padding(.bottom, 16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(sidebarColor)
    }

    private enum StepDisplayState { case todo, active, done }

    private var stepOneState: StepDisplayState {
        if model.phase == .succeeded || model.hasDeviceSelection { return .done }
        return model.isBusy ? .done : .active
    }
    private var stepTwoState: StepDisplayState {
        if model.phase == .succeeded || model.phase == .archiving { return .done }
        if model.hasDeviceSelection { return .active }
        return .todo
    }
    private var stepThreeState: StepDisplayState {
        if model.phase == .succeeded { return .done }
        if model.phase == .archiving { return .active }
        return .todo
    }

    private func stepRow(number: Int, title: String, state: StepDisplayState, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(state == .active ? Color.accentColor : (state == .done ? Color.green : Color.clear))
                        .frame(width: 20, height: 20)
                    if state == .done {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    } else {
                        Text("\(number)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(state == .active ? Color.white : Color.secondary)
                    }
                    if state == .todo {
                        Circle().strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1).frame(width: 20, height: 20)
                    }
                }
                Text(title)
                    .font(.system(size: 12.5, weight: state == .active ? .semibold : .regular))
                    .foregroundStyle(state == .todo ? Color.secondary : Color.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(state == .active ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .disabled(number != 1 && state == .todo)
    }

    private var originLegend: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("来源提示")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            legendRow(color: .green, text: "本机拍摄（相机型号一致）")
            legendRow(color: .orange, text: "待确认（信息不足）")
            legendRow(color: Color.gray.opacity(0.65), text: "已排除（下载／截图等）")
        }
        .padding(.horizontal, 8)
    }

    private func legendRow(color: Color, text: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var recentImportsSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("最近导入")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
            if model.recentImports.isEmpty {
                Text("完成一次导入后，这里会保留入口")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 8)
            } else {
                ForEach(model.recentImports.prefix(3)) { item in
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: item.path))
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(.secondary)
                            Text(item.folderName).font(.system(size: 10.5)).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 2)
                            Text(shortDayText(item.date)).font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("在 Finder 中打开 \(item.path)")
                }
            }
        }
    }

    // MARK: - Center area

    @ViewBuilder
    private var centerArea: some View {
        if let group = detailGroup {
            cityDetailView(group)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    centerHeader
                    if model.hasDeviceSelection {
                        citySelectionSection
                    } else {
                        tripInfoForm
                    }
                }
                .padding(26)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(canvasColor)
        }
    }

    private var centerHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(model.hasDeviceSelection ? "选择要导入的城市" : "导入旅行素材")
                    .font(.system(size: 23, weight: .semibold))
                Text(model.hasDeviceSelection
                     ? "勾选城市卡片即可整城导入；点击卡片或城市名可进入详情逐个核对。无定位的照片会按拍摄时间归入邻近城市。"
                     : "连接 iPhone，按日期和城市挑选原片，复制到 Mac 或移动硬盘。只复制，源文件保持不变。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if model.hasDeviceSelection, model.inferredPlaceCount > 0 {
                Label("已按时间推断 \(model.inferredPlaceCount) 项无定位素材", systemImage: "location.circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.blue)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.blue.opacity(0.1), in: Capsule())
            }
        }
    }

    // MARK: - Step 1 form

    private var tripInfoForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            cardContainer(padding: 0) {
                VStack(spacing: 0) {
                    formRow("旅行名称") {
                        TextField("例如：关西红叶五日", text: $model.travelName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 13.5))
                            .controlSize(.large)
                            .accessibilityLabel("旅行名称")
                    }
                    formDivider
                    formRow("日期范围") {
                        HStack(spacing: 10) {
                            DatePicker("开始日期", selection: $model.startDate, displayedComponents: .date)
                                .labelsHidden()
                                .datePickerStyle(.field)
                                .controlSize(.large)
                                .frame(maxWidth: 175)
                                .accessibilityLabel("开始日期")
                            Text("至").font(.system(size: 12)).foregroundStyle(.secondary)
                            DatePicker("结束日期", selection: $model.endDate, displayedComponents: .date)
                                .labelsHidden()
                                .datePickerStyle(.field)
                                .controlSize(.large)
                                .frame(maxWidth: 175)
                                .accessibilityLabel("结束日期")
                            Spacer(minLength: 0)
                        }
                    }
                    if model.sourceKind == .iphone {
                        formDivider
                        formRow("拍摄时区") {
                            Picker("旅行拍摄时区", selection: $model.timeZoneIdentifier) {
                                ForEach(Self.timeZoneChoices, id: \.identifier) { choice in
                                    Text(choice.label).tag(choice.identifier)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .controlSize(.large)
                        }
                    }
                    formDivider
                    formRow("素材来源") {
                        VStack(alignment: .leading, spacing: 10) {
                            if model.sourceKind == .folder {
                                sourceKindSegmented
                                folderSourceSelector
                                folderSourceInfoCard
                            } else {
                                phoneSourceRow
                            }
                        }
                    }
                    formDivider
                    formRow("保存到") {
                        destinationRow
                    }
                }
            }
            .disabled(model.isBusy)

            if model.sourceKind == .iphone {
                networkToggleCard
            }

            Text(model.inputHint)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var sourceKindSegmented: some View {
        Picker("素材来源类型", selection: $model.sourceKind) {
            ForEach(AppModel.SourceKind.allCases) { kind in
                Text(kind == .iphone ? "iPhone（数据线）" : "文件夹").tag(kind)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 280)
    }

    private func formRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 16) {
            Text(label)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .leading)
            content()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var formDivider: some View {
        Divider().padding(.leading, 96)
    }

    private var phoneSourceRow: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.accentColor.opacity(0.1))
                .frame(width: 36, height: 36)
                .overlay(Image(systemName: "iphone").font(.system(size: 18)).foregroundStyle(Color.accentColor))
            VStack(alignment: .leading, spacing: 3) {
                if phone.devices.isEmpty {
                    Text("未检测到已连接的 iPhone")
                        .font(.system(size: 13, weight: .medium))
                } else {
                    Picker("选择 iPhone", selection: Binding(
                        get: { phone.selectedDeviceID },
                        set: { phone.selectedDeviceID = $0 }
                    )) {
                        Text("请选择 iPhone").tag(nil as String?)
                        ForEach(phone.devices, id: \.id) { device in
                            Text(device.name).tag(Optional(device.id))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: 260, alignment: .leading)
                }
                HStack(spacing: 5) {
                    Circle().fill(phone.isReady ? Color.green : Color.orange).frame(width: 6, height: 6)
                    Text(phone.statusMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Button("查找设备") { model.findPhones() }
                .buttonStyle(.bordered)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(canvasColor, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(cardBorder))
    }

    private var folderSourceSelector: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.accentColor.opacity(0.1))
                .frame(width: 36, height: 36)
                .overlay(Image(systemName: "folder").font(.system(size: 17)).foregroundStyle(Color.accentColor))
            VStack(alignment: .leading, spacing: 2) {
                Text(model.sourceURL?.lastPathComponent ?? "选择素材文件夹")
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                if let url = model.sourceURL {
                    Text(url.path)
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                } else {
                    Text("支持相机存储卡、外置磁盘和普通文件夹").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(model.sourceURL == nil ? "选择…" : "更改…") { model.chooseFolder(isSource: true) }
                .buttonStyle(.bordered)
        }
        .padding(12)
        .background(canvasColor, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(cardBorder))
        .help(model.sourceURL?.path ?? "选择素材文件夹")
    }

    private var destinationRow: some View {
        Button { model.chooseFolder(isSource: false) } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.accentColor.opacity(0.1))
                    .frame(width: 36, height: 36)
                    .overlay(Image(systemName: "folder").font(.system(size: 17)).foregroundStyle(Color.accentColor))
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.destinationURL?.lastPathComponent ?? "选择保存位置")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(model.destinationURL?.path ?? "保存后在此新建旅行文件夹")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(model.destinationURL == nil ? "选择…" : "更改…")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
            }
            .padding(12)
            .background(canvasColor, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(cardBorder))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .help(model.destinationURL?.path ?? "选择保存位置")
        .accessibilityLabel("保存到：\(model.destinationURL?.path ?? "未选择")")
    }

    private var networkToggleCard: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("离线城市库未命中时联网查询")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("开启后仅把未命中的坐标发送给 Apple 地理编码，不上传照片或视频。默认关闭。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("离线城市库未命中时联网查询", isOn: Binding(
                get: { phone.allowsNetworkGeocoding },
                set: { phone.allowsNetworkGeocoding = $0 }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
        }
        .padding(16)
        .background(cardFill, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(cardBorder))
        .disabled(model.isBusy)
    }

    private var privacyHelpContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("扫描、定位与隐私说明")
                .font(.system(size: 14, weight: .semibold))
            Text("• 只读取相册公开的照片和视频主列表，先按目录日期预筛（±7 天余量），再核对旅行日期附近的拍摄元数据。保持手机解锁亮屏、不要使用 iPhone 镜像。")
            Text("• 无定位素材会按拍摄时间参考前后 12 小时内（前后同城可放宽至 36 小时）的有定位素材归入城市；仍无法判断的留在“位置未知”。")
            Text("• 城市默认用内置离线城市库离线匹配，不联网；原片通过数据线复制，不主动从 iCloud 下载。")
            Text("• 缩略图来自公开设备预览接口，只缓存在内存中，导入时暂停读取。")
            Text("• LRF 是 DJI 低清代理视频（不是调色 LUT），会连同 LRV／THM／AAE 一起自动忽略。")
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    // Folder preflight info: media count/size, ignored LRF and sibling volumes.
    @ViewBuilder
    private var folderSourceInfoCard: some View {
        if let url = model.sourceURL {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: "internaldrive.fill").foregroundStyle(Color.accentColor).font(.system(size: 11))
                    Text(url.lastPathComponent).font(.system(size: 11.5, weight: .semibold))
                    Spacer()
                    if let info = model.sourceInspection {
                        Text("\(info.mediaCount) 个媒体文件 · \(Self.byteCount(info.mediaBytes))")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    } else {
                        Text("正在统计文件大小…").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                if let info = model.sourceInspection {
                    HStack(spacing: 6) {
                        Text("来源路径：\(url.path)").font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if info.lrfCount > 0 {
                            Text("忽略 \(info.lrfCount) 个 LRF 代理文件（\(Self.byteCount(info.lrfBytes))）")
                                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        }
                    }
                    if info.mediaCount == 0 {
                        Text("这个文件夹里没有找到支持的媒体文件，可能是选错了存储卷（相机机身存储和存储卡是两个独立盘符）。")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !infoSiblingsEmpty {
                    Divider()
                    ForEach(model.sourceInspection?.siblingCameraVolumes ?? []) { vol in
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).font(.system(size: 12))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("另有存储卷未选：\(vol.name)")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text("\(vol.videoCount) 段视频 · 共 \(Self.byteCount(vol.mediaBytes))")
                                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("改选 \(vol.name)") { model.setFolder(vol.url, isSource: true) }
                                .font(.system(size: 11)).buttonStyle(.bordered).controlSize(.small)
                        }
                        .padding(8)
                        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                    }
                    if (model.sourceInspection?.siblingCameraVolumes.count ?? 0) > 0 {
                        Text("运动相机机身内置存储和 SD 卡会显示为两个独立盘符，需要分别导入。如果提示目标文件夹已存在，请修改旅行名称（例如加“机身”或“卡”后缀）。")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(10)
            .background(cardFill, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(cardBorder))
        }
    }

    private var infoSiblingsEmpty: Bool { model.sourceInspection?.siblingCameraVolumes.isEmpty ?? true }

    // MARK: - Step 2 city cards

    private var citySelectionSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                    TextField("筛选城市", text: $cityFilter)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !cityFilter.isEmpty {
                        Button { cityFilter = "" } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(width: 190)
                .background(cardFill, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(cardBorder))

                Button { model.selectAllCapturedHere() } label: {
                    Text("一键选本机拍摄（\(model.capturedHereCount)）")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor.opacity(0.55)))
                }
                .buttonStyle(.plain)
                .disabled(model.capturedHereCount == 0)
                .help("选中所有城市及位置未知中判定为本机拍摄的素材")

                Button("全选城市") { model.setAllKnownGroupsSelected(true) }
                    .buttonStyle(.bordered)
                    .help("选中全部城市（含待确认与已排除项）")
                Button("清空勾选") { model.clearSelection() }
                    .buttonStyle(.bordered)
                    .disabled(!model.hasPlaceSelection)
                Spacer(minLength: 0)
            }
            .disabled(model.phase != .ready)

            if model.matchedAssetCount == 0 {
                cardContainer(padding: 24) {
                    VStack(spacing: 10) {
                        Image(systemName: "photo.on.rectangle.angled").font(.system(size: 28)).foregroundStyle(.secondary)
                        Text("这个日期范围内没有可导入的素材，可返回旅行信息修改日期后重新扫描。")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 290, maximum: 430), spacing: 14)], alignment: .leading, spacing: 14) {
                    ForEach(filteredKnownGroups) { group in
                        cityCard(group)
                    }
                    ForEach(filteredUnknownGroups) { group in
                        cityCard(group)
                    }
                }
                if filteredKnownGroups.isEmpty && filteredUnknownGroups.isEmpty {
                    Text("没有名称包含“\(cityFilter)”的城市。")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .padding(12)
                }
            }
        }
    }

    private var filteredKnownGroups: [DevicePlaceGroup] {
        let base = model.locationGroups.filter { !$0.isUnknown }
        guard !cityFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return base }
        return base.filter { $0.name.localizedCaseInsensitiveContains(cityFilter) }
    }

    private var filteredUnknownGroups: [DevicePlaceGroup] {
        let base = model.locationGroups.filter(\.isUnknown)
        guard !cityFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return base }
        return base.filter { $0.name.contains(cityFilter) || "位置未知".contains(cityFilter) }
    }

    private func cityCard(_ group: DevicePlaceGroup) -> some View {
        let selected = model.selectedCount(in: group)
        let total = group.assets.count
        let capturedCount = model.capturedHereCount(in: group)
        let capturedSelected = group.assets.filter { $0.origin.verdict == .capturedHere && model.isAssetSelected($0.id, in: group) }.count
        let exactCapturedOnly = capturedCount > 0 && capturedSelected == capturedCount && selected == capturedCount
        let inferredCount = group.assets.filter(\.placeIsInferred).count
        let checkboxIcon = selected == 0 ? "square" : (exactCapturedOnly ? "checkmark.square.fill" : "minus.square.fill")
        let coverAsset = group.assets.first(where: { $0.origin.verdict != .excluded }) ?? group.assets.first
        let allSelected = total > 0 && selected == total

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                detailGroupID = group.id
                focusedAssetID = nil
            } label: {
                Group {
                    if group.isUnknown {
                        ZStack {
                            Rectangle().fill(Color.gray.opacity(0.08)).frame(height: 64)
                            Image(systemName: "location.slash").font(.system(size: 22)).foregroundStyle(.secondary.opacity(0.6))
                        }
                    } else if let coverAsset {
                        AssetThumbnailImage(model: model, assetID: coverAsset.id, pixelSize: 480, cornerRadius: 0,
                                            placeholderSymbol: "photo")
                            .frame(height: 136)
                            .frame(maxWidth: .infinity)
                            .clipped()
                    } else {
                        ZStack {
                            Rectangle().fill(Color.gray.opacity(0.1)).frame(height: 136)
                            Image(systemName: "photo").font(.system(size: 24)).foregroundStyle(.secondary)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 9) {
                    Button { model.toggleGroupCapturedHere(group.id) } label: {
                        Image(systemName: checkboxIcon)
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(selected == 0 ? Color.secondary.opacity(0.65) : Color.accentColor)
                            .frame(width: 22, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(capturedCount == 0)
                    .help("勾选此城市判定为「本机拍摄」的 \(capturedCount) 项素材（不含已排除和待确认）")
                    .accessibilityLabel("\(exactCapturedOnly ? "取消选择" : "选择")\(cityTitle(group))本机拍摄素材")

                    VStack(alignment: .leading, spacing: 3) {
                        Button {
                            detailGroupID = group.id
                            focusedAssetID = nil
                        } label: {
                            Text(cityTitle(group))
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .help("进入 \(cityTitle(group)) 查看缩略图详情")
                        Text(cityBreadcrumb(group) ?? model.originSummary(in: group))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Button {
                        detailGroupID = group.id
                        focusedAssetID = nil
                    } label: {
                        HStack(spacing: 6) {
                            if inferredCount > 0 {
                                Text("推断 \(inferredCount)")
                                    .font(.system(size: 10, weight: .medium)).foregroundStyle(Color.blue)
                                    .padding(.horizontal, 6).padding(.vertical, 3)
                                    .background(Color.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 5))
                            }
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("展开查看缩略图核对")
                }

                HStack(spacing: 10) {
                    originCountDot(color: .green, label: "本机", count: group.assets.filter { $0.origin.verdict == .capturedHere }.count)
                    originCountDot(color: .orange, label: "待确认", count: group.assets.filter { $0.origin.verdict == .needsReview }.count)
                    originCountDot(color: Color.gray.opacity(0.65), label: "排除", count: group.assets.filter { $0.origin.verdict == .excluded }.count)
                    Spacer(minLength: 0)
                }

                AccentBar(fraction: total > 0 ? Double(selected) / Double(total) : 0, height: 4)

                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        ForEach(Array(group.assets.prefix(3))) { asset in
                            AssetThumbnailImage(model: model, assetID: asset.id, pixelSize: 160, cornerRadius: 4,
                                                placeholderSymbol: asset.kind == .video ? "video" : "photo")
                                .frame(width: 30, height: 30)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.black.opacity(0.06)))
                        }
                    }
                    Spacer(minLength: 4)
                    Text("\(selected) / \(total)")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).monospacedDigit()
                    Button(allSelected ? "取消全选" : "全选本城") { model.toggleAllInGroup(group.id) }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor)
                        .help("选择此城全部 \(total) 项素材（含已排除和待确认），或全部取消")
                    Button {
                        detailGroupID = group.id
                        focusedAssetID = nil
                    } label: {
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("展开查看缩略图核对")
                }
            }
            .padding(.horizontal, 13)
            .padding(.top, 11)
            .padding(.bottom, 12)
        }
        .background(cardFill)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(selected > 0 ? Color.accentColor.opacity(0.55) : cardBorder, lineWidth: selected > 0 ? 1.4 : 1)
        )
        .shadow(color: Color.black.opacity(0.03), radius: 4, y: 1)
        .disabled(model.phase != .ready)
    }

    private func originCountDot(color: Color, label: String, count: Int) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text("\(label) \(count)").font(.system(size: 10.5)).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    // MARK: - City detail

    private func cityListColumn(_ selectedGroup: DevicePlaceGroup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("城市")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.top, 18)
            ScrollView {
                VStack(spacing: 3) {
                    ForEach(model.locationGroups) { group in
                        Button {
                            detailGroupID = group.id
                            focusedAssetID = nil
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(cityTitle(group))
                                    .font(.system(size: 12, weight: group.id == selectedGroup.id ? .semibold : .regular))
                                    .lineLimit(1)
                                Text("\(model.selectedCount(in: group)) / \(group.assets.count)")
                                    .font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(group.id == selectedGroup.id ? Color(nsColor: .textBackgroundColor) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
            }
            Spacer(minLength: 8)
        }
        .background(sidebarColor)
    }

    private func cityDetailView(_ group: DevicePlaceGroup) -> some View {
        let nonExcluded = group.assets.filter { $0.origin.verdict != .excluded }
        let sortedNonExcluded = detailSortByTime
            ? nonExcluded.sorted { ($0.captureDate ?? .distantPast) < ($1.captureDate ?? .distantPast) }
            : nonExcluded
        let excluded = group.assets.filter { $0.origin.verdict == .excluded }
        let selected = model.selectedCount(in: group)
        let capturedCount = model.capturedHereCount(in: group)
        let inferredCount = group.assets.filter(\.placeIsInferred).count
        let reviewCount = group.assets.filter { $0.origin.verdict == .needsReview }.count

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 16) {
                    Button {
                        detailGroupID = nil
                        focusedAssetID = nil
                    } label: {
                        Label("所有城市", systemImage: "chevron.left")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.borderless)

                    Spacer()
                    Button { detailSortByTime.toggle() } label: {
                        Label("按拍摄时间排序", systemImage: detailSortByTime ? "checkmark.circle.fill" : "arrow.up.arrow.down")
                            .font(.system(size: 11.5))
                            .foregroundStyle(detailSortByTime ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.borderless)
                }

                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(cityTitle(group)).font(.system(size: 23, weight: .semibold))
                        if let crumb = cityBreadcrumb(group) {
                            Text(crumb).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        }
                        Text(detailDateRangeText(group)).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
                        detailStatChip("本机拍摄 \(model.capturedHereCount(in: group))", color: .green)
                        detailStatChip("待确认 \(reviewCount)", color: .orange)
                        detailStatChip("已排除 \(excluded.count)", color: .secondary)
                        if inferredCount > 0 { detailStatChip("推断 \(inferredCount)", color: .blue) }
                    }
                }

                HStack(spacing: 8) {
                    Button("只选本机拍摄（\(capturedCount)）") { model.selectCapturedHere(in: group.id) }
                        .disabled(capturedCount == 0 || model.phase != .ready)
                    Button("全选本城（含排除）") {
                        if group.isUnknown { model.selectUnknownGroup(group.id, selected: true) }
                        else { model.selectLocation(group.id, selected: true) }
                    }
                    .disabled(model.phase != .ready)
                    Button("全不选") {
                        if group.isUnknown { model.selectUnknownGroup(group.id, selected: false) }
                        else { model.selectLocation(group.id, selected: false) }
                    }
                    .disabled(model.phase != .ready)
                    Spacer(minLength: 8)
                    Text("已选 \(selected) / \(group.assets.count)")
                        .font(.system(size: 12, weight: .medium)).monospacedDigit()
                }
                .font(.system(size: 12))
                .buttonStyle(.bordered)
                .controlSize(.regular)

                if sortedNonExcluded.isEmpty {
                    Text(group.isUnknown ? "位置未知分组内均为已排除项，可展开下方已排除列表核对。" : "当前没有非排除素材，可在下方已排除列表手动勾选。")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 126, maximum: 185), spacing: 11)], alignment: .leading, spacing: 11) {
                        ForEach(sortedNonExcluded) { asset in
                            AssetThumbnailCard(model: model, group: group, asset: asset) { id in
                                focusedAssetID = id
                            }
                        }
                    }
                }

                if !excluded.isEmpty {
                    DisclosureGroup {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 126, maximum: 185), spacing: 11)], alignment: .leading, spacing: 11) {
                            ForEach(excluded) { asset in
                                AssetThumbnailCard(model: model, group: group, asset: asset) { id in
                                    focusedAssetID = id
                                }
                            }
                        }
                        .padding(.top, 10)
                    } label: {
                        Text("已排除 \(excluded.count) 项（多为下载、截图或无拍摄参数）· 展开可看图核对并手动勾选")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .background(cardFill, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(cardBorder))
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .background(canvasColor)
    }

    private func detailStatChip(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(color.opacity(0.11), in: Capsule())
            .fixedSize(horizontal: true, vertical: false)
    }

    private func detailDateRangeText(_ group: DevicePlaceGroup) -> String {
        let days = Set(group.assets.map(\.captureDay.description)).sorted()
        if let first = days.first, let last = days.last {
            return first == last ? first : "\(first) – \(last)"
        }
        return ""
    }

    // MARK: - Right inspector panel

    private var rightPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let context = focusedAssetContext {
                quickLookPanel(context.group, context.asset)
            } else {
                previewPanel
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(sidebarColor)
    }

    private var previewPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("导入预览").font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Text(previewBadgeText)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(statusColor.opacity(0.12), in: Capsule())
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "folder")
                            .font(.system(size: 20))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.folderName)
                                .font(.system(size: 12.5, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(model.destinationURL?.path ?? "保存后在此新建此文件夹")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(canvasColor, in: RoundedRectangle(cornerRadius: 9))

                    if model.sourceKind == .iphone {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("实况照片").font(.system(size: 11.5, weight: .medium))
                            Picker("实况照片导入方式", selection: Binding(
                                get: { model.livePhotoImportMode },
                                set: { model.setLivePhotoImportMode($0) }
                            )) {
                                Text("完整实况").tag(LivePhotoImportMode.complete)
                                Text("仅静态照片").tag(LivePhotoImportMode.stillOnly)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .accessibilityLabel("实况照片导入方式")
                            .disabled(!model.canChangeLivePhotoImportMode)
                        }
                        Divider()
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(model.preview.map { String($0.assetCount ?? $0.fileCount) } ?? "0")
                                .font(.system(size: 32, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                            Text(model.sourceKind == .iphone ? "项素材" : "个文件")
                                .foregroundStyle(.secondary).font(.system(size: 12))
                            Spacer()
                        }
                        if model.hasDeviceSelection {
                            Text("已选 \(model.selectedAssetCount) / 共 \(model.matchedAssetCount) 项")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Text(model.preview.map { Self.byteCount($0.totalBytes) } ?? "0 KB")
                            .font(.system(size: 15, weight: .semibold))
                            .monospacedDigit()
                        if model.sourceKind == .iphone {
                            Text("照片 \(model.preview?.count(.photo) ?? 0) 项 · 视频 \(model.preview?.count(.video) ?? 0) 项 · 共 \(model.preview?.fileCount ?? 0) 个文件")
                                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            VStack(spacing: 6) {
                                mediaRow(.video, symbol: "video")
                                mediaRow(.photo, symbol: "photo")
                                mediaRow(.audio, symbol: "music.note")
                            }
                        }
                    }

                    if let resume = model.resumeStatus {
                        Label("可继续上次未完成的导入（已校验 \(resume.completedFiles) / \(resume.totalFiles) 个文件）", systemImage: "arrow.clockwise.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    previewStatusArea
                }
            }

            Divider().padding(.vertical, 4)

            VStack(spacing: 9) {
                if let reason = model.importBlockedReason {
                    Text(reason)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                panelBottomActions

                HStack(spacing: 5) {
                    Image(systemName: "checkmark.shield").font(.system(size: 11)).foregroundStyle(.secondary)
                    Text("仅复制素材，源文件保持不变").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 14)
        }
    }

    @ViewBuilder
    private var panelBottomActions: some View {
        if model.isBusy {
            primaryActionButton(title: model.isCancelling ? "正在取消…" : "取消任务", enabled: !model.isCancelling) { model.cancel() }
        } else if model.phase == .succeeded {
            primaryActionButton(title: "在 Finder 中打开", enabled: true) { model.openResult() }
            Button("查看完成摘要") { outcomeIsSuccess = true; showOutcomeModal = true }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
                .controlSize(.large)
            Button("重新扫描") { model.scan() }
                .buttonStyle(.borderless)
                .font(.system(size: 11.5))
                .foregroundStyle(Color.accentColor)
                .disabled(!model.canScan)
        } else if model.preview == nil {
            primaryActionButton(title: "扫描素材", enabled: model.canScan) { model.scan() }
        } else {
            primaryActionButton(title: model.resumeStatus != nil ? "继续导入" : "导入所选素材", enabled: model.canArchive) { model.archive() }
            Button("重新扫描") { model.scan() }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
                .controlSize(.large)
                .disabled(!model.canScan)
            if model.resultURL != nil && model.phase != .ready {
                Button("在 Finder 中打开已有结果") { model.openResult() }
                    .buttonStyle(.borderless).font(.system(size: 11)).foregroundStyle(Color.accentColor)
            }
            HStack(spacing: 12) {
                if model.resumeStatus != nil, model.phase == .ready {
                    Button("放弃断点") { model.discardResume() }
                        .buttonStyle(.borderless).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                if model.hasDeviceSelection {
                    Button("返回修改旅行信息") { model.resetForNewSettings() }
                        .buttonStyle(.borderless).font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func quickLookPanel(_ group: DevicePlaceGroup, _ asset: DeviceTravelAsset) -> some View {
        let selected = model.isAssetSelected(asset.id, in: group)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("快速查看").font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Button { focusedAssetID = nil } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("关闭快速查看，回到导入预览")
            }

            ZStack {
                Color.black.opacity(0.88)
                AssetThumbnailImage(model: model, assetID: asset.id, pixelSize: 480, cornerRadius: 0,
                                    placeholderSymbol: asset.kind == .video ? "video" : "photo",
                                    fill: false, darkBackdrop: true)
            }
            .frame(height: 208)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 4) {
                Text(asset.name).font(.system(size: 13, weight: .semibold)).lineLimit(2).textSelection(.enabled)
                Text("\(asset.captureDate.map { Self.dateTimeText($0) } ?? asset.captureDay.description) · \(asset.kind == .photo && asset.fileIDs.count == 2 ? "实况照片（2 个文件）" : asset.kind.label) · \(asset.coordinate == nil ? "无 GPS" : "有 GPS")")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(asset.origin.verdict.label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(originColor(for: asset.origin.verdict))
                Text(asset.origin.reason)
                    .font(.system(size: 11))
                    .foregroundStyle(.primary.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(originColor(for: asset.origin.verdict).opacity(0.09), in: RoundedRectangle(cornerRadius: 9))

            if asset.placeIsInferred {
                VStack(alignment: .leading, spacing: 5) {
                    Text("按时间推断城市")
                        .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color.blue)
                    Text(asset.placeInferenceNote ?? "无定位，参考前后有定位素材的拍摄时间归入此城市")
                        .font(.system(size: 11))
                        .foregroundStyle(.primary.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
            }

            HStack(spacing: 8) {
                Button(selected ? "取消选择此项" : "选择此项") { toggleAsset(asset, in: group) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(model.phase != .ready)
                Button("关闭") { focusedAssetID = nil }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
            }

            Spacer()
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func toggleAsset(_ asset: DeviceTravelAsset, in group: DevicePlaceGroup) {
        let selected = model.isAssetSelected(asset.id, in: group)
        if group.isUnknown { model.selectUnknownAsset(asset.id, selected: !selected) }
        else { model.selectKnownAsset(asset.id, in: group.id, selected: !selected) }
    }

    private var previewBadgeText: String {
        if model.preview == nil { return model.phase == .scanning ? "扫描中" : "待扫描" }
        if model.canArchive { return "可导入" }
        return model.statusLabel
    }

    @ViewBuilder
    private var previewStatusArea: some View {
        let blocking = (model.preview?.issues ?? []).filter(\.isBlocking)
        let info = (model.preview?.issues ?? []).filter { !$0.isBlocking }
        if let message = model.errorMessage, !message.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Label(model.phase == .cancelled ? "已取消" : "需要处理", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(model.phase == .cancelled ? Color.secondary : Color.red)
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(model.phase == .cancelled ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((model.phase == .cancelled ? Color.gray : Color.red).opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }

        if !blocking.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("有 \(blocking.count) 个问题阻止导入", systemImage: "xmark.octagon.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.red)
                let shown = showAllBlockingIssues ? blocking : Array(blocking.prefix(3))
                ForEach(shown) { issue in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(issue.name).font(.system(size: 10.5, weight: .medium)).lineLimit(2)
                        Text(issue.message).font(.system(size: 10)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if issue.id != shown.last?.id { Divider() }
                }
                if blocking.count > 3 {
                    Button(showAllBlockingIssues ? "收起问题列表" : "查看全部 \(blocking.count) 个问题") {
                        showAllBlockingIssues.toggle()
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.accentColor)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        } else if model.phase != .succeeded, let preview = model.preview, preview.fileCount == 0 {
            Text(model.hasDeviceSelection
                 ? (model.hasPlaceSelection ? "当前勾选没有可导入的文件，可进入城市详情核对排除项。" : "勾选城市卡片即可选择整城素材，无需进入详情。")
                 : "没有匹配当前日期范围的素材。")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if model.phase != .succeeded, model.preview?.canArchive == true {
            Label(previewReadyNote, systemImage: "info.circle")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        if model.phase == .succeeded, let result = model.result {
            VStack(alignment: .leading, spacing: 4) {
                Label("已导入并校验 \(result.fileCount) 个文件", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.green)
                Text(Self.byteCount(result.totalBytes)).font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }

        if !info.isEmpty {
            DisclosureGroup(isExpanded: $showInfoIssues) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(info.prefix(40))) { issue in
                        VStack(alignment: .leading, spacing: 2) {
                            if !issue.name.isEmpty {
                                Text(issue.name).font(.system(size: 10, weight: .medium))
                            }
                            Text(issue.message).font(.system(size: 10)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if info.count > 40 {
                        Text("其余 \(info.count - 40) 条同类元数据提示从略")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
            } label: {
                Text("查看 \(info.count) 条提示（不阻止导入）")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }

    private var previewReadyNote: String {
        let renameNote = (model.preview?.issues ?? []).first { $0.id == "selection:renamed-duplicates" }
        let base = "已准备好导入，只复制原件、不修改源内容。"
        return renameNote != nil ? "同名文件会自动加序号区分。" : base
    }

    private func mediaRow(_ kind: MediaKind, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            Text(kind.label)
            Spacer()
            Text(model.preview.map { "\($0.count(kind)) 个" } ?? "—").monospacedDigit()
        }
        .font(.system(size: 11.5))
    }

    private var statusColor: Color {
        switch model.phase {
        case .succeeded: return .green
        case .failed: return .red
        case .archiving, .scanning: return .accentColor
        case .ready: return model.canArchive ? .green : .orange
        default: return .secondary
        }
    }

    private func primaryActionButton(title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            guard enabled else { return }
            action()
        } label: {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(enabled ? Color.accentColor : Color.accentColor.opacity(0.35),
                            in: RoundedRectangle(cornerRadius: 8))
                .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(model.importBlockedReason ?? title)
    }

    // MARK: - Progress & outcome modals

    private func modalScrim<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.28).ignoresSafeArea()
            content()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { }
    }

    private var progressModalCard: some View {
        VStack(spacing: 16) {
            if model.phase == .scanning {
                ProgressView()
                    .controlSize(.large)
                    .scaleEffect(1.3)
                    .frame(height: 46)
                Text("正在扫描素材").font(.system(size: 17, weight: .semibold))
                Text("\(model.travelName) · 目标文件夹 \(model.folderName)")
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                VStack(spacing: 6) {
                    ProgressView().progressViewStyle(.linear)
                    if let value = model.scanProgress {
                        Text("已检查 \(value.visitedFiles) 项 · \(value.currentFile)")
                            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    } else {
                        Text("正在准备设备会话…").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                tipBox(text: model.sourceKind == .iphone
                       ? "保持 iPhone 解锁亮屏并连接数据线。取消后尚未创建旅行文件夹。"
                       : "正在核对文件拍摄日期与元数据，请稍候；取消不会修改源文件。")
            } else {
                let value = model.archiveProgress
                ZStack {
                    Circle().stroke(Color.gray.opacity(0.18), lineWidth: 8)
                    Circle()
                        .trim(from: 0, to: min(1, max(0, value?.fraction ?? 0)))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(Int(((value?.fraction ?? 0) * 100).rounded()))%")
                        .font(.system(size: 16, weight: .semibold)).monospacedDigit()
                }
                .frame(width: 86, height: 86)

                Text("正在导入 \(model.preview.map { String($0.assetCount ?? $0.fileCount) } ?? "\(model.preview?.fileCount ?? 0)") 项素材")
                    .font(.system(size: 17, weight: .semibold))
                Text("\(model.travelName) → \(model.folderName)")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)

                HStack(spacing: 8) {
                    stageStep(index: 1, title: "复制素材", active: value?.stage != .verifying, done: value?.stage == .verifying)
                    Rectangle().fill(Color.gray.opacity(0.3)).frame(width: 36, height: 1)
                    stageStep(index: 2, title: "本地校验", active: value?.stage == .verifying, done: false)
                }

                HStack(alignment: .top, spacing: 10) {
                    progressStat("已复制", "\(Self.byteCount(model.archiveCopiedBytes)) / \(Self.byteCount(model.archiveTotalCopyBytes))")
                    progressStat("速度", model.archiveCopySpeedMBps.map { String(format: "%.1f MB/s", $0) } ?? "—")
                    progressStat("预计剩余", remainingEstimateText)
                }

                AccentBar(fraction: value?.fraction ?? 0, height: 5)

                Text((value?.currentFile ?? "").isEmpty ? "准备复制…" : "正在\(value?.stage == .verifying ? "校验" : "复制") \(value?.currentFile ?? "")")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .center)

                tipBox(text: model.sourceKind == .iphone
                       ? "保持 iPhone 解锁并连接。取消或中断后，可用「继续导入」从断点恢复，已校验的文件不会重复复制。"
                       : "保持外置存储连接。取消或中断后，重新扫描相同选择可继续导入，已校验的文件不会重复复制。")
            }

            Button(model.isCancelling ? "正在安全停止…" : "取消任务") { model.cancel() }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .frame(minWidth: 150)
                .disabled(model.isCancelling)
        }
        .padding(28)
        .frame(width: 440)
        .background(cardFill, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: Color.black.opacity(0.22), radius: 28, y: 12)
    }

    private func stageStep(index: Int, title: String, active: Bool, done: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().fill(done || active ? Color.accentColor : Color.gray.opacity(0.3)).frame(width: 7, height: 7)
            Text("\(index) \(title)")
                .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                .foregroundStyle(done || active ? Color.primary : Color.secondary)
        }
    }

    private func progressStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 10.5)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 12, weight: .semibold)).monospacedDigit().lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var remainingEstimateText: String {
        guard model.archiveProgress?.stage != .verifying,
              let speed = model.archiveCopySpeedMBps, speed > 0, model.archiveTotalCopyBytes > 0 else { return "计算中…" }
        let remainingSeconds = Double(max(0, model.archiveTotalCopyBytes - model.archiveCopiedBytes)) / (speed * 1_048_576)
        guard remainingSeconds.isFinite, remainingSeconds < 86400 else { return "计算中…" }
        return "约 \(Self.durationText(remainingSeconds))"
    }

    private func tipBox(text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "shield.checkered").font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 1)
            Text(text).font(.system(size: 10.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(canvasColor, in: RoundedRectangle(cornerRadius: 9))
    }

    private var outcomeModalCard: some View {
        VStack(spacing: 14) {
            if outcomeIsSuccess, let result = model.result {
                ZStack {
                    Circle().fill(Color.green).frame(width: 62, height: 62)
                    Image(systemName: "checkmark").font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
                }
                .padding(.bottom, 2)
                Text("导入完成").font(.system(size: 18, weight: .semibold))
                Text("已导入并校验 \(result.fileCount) 个文件 · \(Self.byteCount(result.totalBytes))")
                    .font(.system(size: 12)).foregroundStyle(.secondary)

                outcomeFolderCard(result.targetURL)

                HStack(spacing: 0) {
                    outcomeStat("照片", "\(model.preview?.count(.photo) ?? 0) 项")
                    outcomeStat("视频", "\(model.preview?.count(.video) ?? 0) 项")
                    outcomeStat(model.sourceKind == .iphone ? "实况照片" : "音频",
                                model.sourceKind == .iphone ? "\(completedLivePhotoGroups) 组" : "\(model.preview?.count(.audio) ?? 0) 项")
                    outcomeStat("用时", Self.durationText(archiveElapsed))
                }
                .padding(.top, 2)

                HStack(spacing: 10) {
                    primaryModalButton(title: "在 Finder 中打开") { model.openResult() }
                        .frame(width: 168)
                    Button("完成") { showOutcomeModal = false }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .frame(width: 92)
                }
                .padding(.top, 4)
                Text("源文件保持不变；可在左侧「最近导入」中再次打开本次结果。")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            } else {
                Image(systemName: model.phase == .cancelled ? "pause.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 50))
                    .foregroundStyle(model.phase == .cancelled ? Color.orange : Color.red)
                Text(model.phase == .cancelled ? "导入已取消" : "导入未完成")
                    .font(.system(size: 18, weight: .semibold))
                Text(model.errorMessage ?? "任务未全部完成。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
                Text("已校验 \(model.completedFiles) / \(model.preview?.fileCount ?? 0) 个文件")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                if model.keptResume {
                    tipBox(text: "已保留断点记录与已校验文件；重新扫描并保持相同选择后，可点击「继续导入」接着复制。")
                }
                if let url = model.resultURL {
                    outcomeFolderCard(url)
                    HStack(spacing: 10) {
                        primaryModalButton(title: "在 Finder 中打开") { model.openResult() }
                            .frame(width: 160)
                        Button("关闭") { showOutcomeModal = false }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .frame(width: 96)
                    }
                } else {
                    Button("关闭") { showOutcomeModal = false }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .frame(width: 120)
                }
            }
        }
        .padding(28)
        .frame(width: 450)
        .background(cardFill, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: Color.black.opacity(0.22), radius: 28, y: 12)
    }

    private func outcomeFolderCard(_ url: URL) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "folder").font(.system(size: 20)).foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Text(url.path).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(11)
        .background(canvasColor, in: RoundedRectangle(cornerRadius: 9))
    }

    private func outcomeStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 10.5)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func primaryModalButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }

    private var completedLivePhotoGroups: Int {
        guard model.sourceKind == .iphone, model.livePhotoImportMode == .complete else { return 0 }
        return model.locationGroups.reduce(0) { partial, group in
            partial + group.assets.filter {
                $0.kind == .photo && $0.fileIDs.count == 2 && model.isAssetSelected($0.id, in: group)
            }.count
        }
    }

    // MARK: - Helpers

    private func cityTitle(_ group: DevicePlaceGroup) -> String {
        if group.isUnknown { return "位置未知" }
        let parts = group.name.split(separator: "·").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.last ?? group.name
    }

    private func cityBreadcrumb(_ group: DevicePlaceGroup) -> String? {
        if group.isUnknown { return "没有可确认城市，且无法按时间可靠推断的素材" }
        let parts = group.name.split(separator: "·").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.count > 1 ? parts.dropLast().joined(separator: " · ") : nil
    }

    private var selectedPhoneName: String {
        phone.devices.first(where: { $0.id == phone.selectedDeviceID })?.name ?? "iPhone"
    }

    private var timeZoneShortName: String {
        TimeZone(identifier: model.timeZoneIdentifier)?.localizedName(for: .generic, locale: Locale(identifier: "zh_CN"))
            ?? model.timeZoneIdentifier
    }

    private var tripDateRangeText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: model.timeZoneIdentifier)
        formatter.dateFormat = "yyyy年M月d日"
        let start = formatter.string(from: model.startDate)
        formatter.dateFormat = "M月d日"
        return "\(start) – \(formatter.string(from: model.endDate))"
    }

    private func shortDayText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd"
        return formatter.string(from: date)
    }

    private struct TimeZoneChoice {
        let identifier: String
        let label: String
    }

    private static let timeZoneChoices: [TimeZoneChoice] = {
        let locale = Locale(identifier: "zh_CN")
        return Array(Set(TimeZone.knownTimeZoneIdentifiers + [TimeZone.current.identifier])).sorted().map { identifier in
            let name = TimeZone(identifier: identifier)?.localizedName(for: .generic, locale: locale)
            return TimeZoneChoice(identifier: identifier, label: name.map { "\($0) · \(identifier)" } ?? identifier)
        }
    }()

    private static func byteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static func durationText(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(max(1, total)) 秒" }
        let mins = total / 60
        let secs = total % 60
        if mins < 60 { return secs > 0 ? "\(mins) 分 \(secs) 秒" : "\(mins) 分钟" }
        return "\(mins / 60) 小时 \(mins % 60) 分"
    }

    private static func dateTimeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter.string(from: date)
    }
}

private func originColor(for verdict: CameraOriginVerdict) -> Color {
    switch verdict {
    case .capturedHere: return .green
    case .needsReview: return .orange
    case .excluded: return .secondary
    }
}

private struct AccentBar: View {
    let fraction: Double
    let height: CGFloat

    var body: some View {
        GeometryReader { geo in
            let clamped = min(1, max(0, fraction))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.gray.opacity(0.18))
                Capsule().fill(Color.accentColor).frame(width: geo.size.width * clamped)
            }
        }
        .frame(height: height)
    }
}

private struct ThumbTaskKey: Hashable {
    let assetID: String
    let size: Int
    let ready: Bool
}

/// Lazily loads a cached thumbnail from IPhoneSource via AppModel. Layout size
/// is fixed by the caller so images arriving never make rows jump.
private struct AssetThumbnailImage: View {
    let model: AppModel
    let assetID: String
    let pixelSize: Int
    let cornerRadius: CGFloat
    let placeholderSymbol: String
    var fill: Bool = true
    var darkBackdrop: Bool = false

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                if fill {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    Image(nsImage: image).resizable().scaledToFit()
                }
            } else {
                Rectangle().fill(darkBackdrop ? Color.black.opacity(0.85) : Color.gray.opacity(0.12))
                Image(systemName: placeholderSymbol)
                    .font(.system(size: darkBackdrop ? 28 : 16))
                    .foregroundStyle(darkBackdrop ? Color.white.opacity(0.35) : Color.secondary.opacity(0.55))
            }
        }
        .task(id: ThumbTaskKey(assetID: assetID, size: pixelSize,
                               ready: model.phase == .ready && !model.isBusy)) {
            image = await model.thumbnail(forAssetID: assetID, maxPixelSize: pixelSize)
        }
    }
}

/// Thumbnail card in city detail: tap image/body to toggle selection, magnifier
/// opens the quick-look inspector on the right.
private struct AssetThumbnailCard: View {
    let model: AppModel
    let group: DevicePlaceGroup
    let asset: DeviceTravelAsset
    let onInspect: (String) -> Void

    private var selected: Bool { model.isAssetSelected(asset.id, in: group) }

    private func toggle() {
        if group.isUnknown { model.selectUnknownAsset(asset.id, selected: !selected) }
        else { model.selectKnownAsset(asset.id, in: group.id, selected: !selected) }
    }

    private var originDotColor: Color { originColor(for: asset.origin.verdict) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                AssetThumbnailImage(model: model, assetID: asset.id, pixelSize: 160, cornerRadius: 0,
                                    placeholderSymbol: asset.kind == .video ? "video" : "photo")
            }
            .frame(maxWidth: .infinity)
            .frame(height: 102)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { toggle() }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 4) {
                    Button { onInspect(asset.id) } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(Color.black.opacity(0.42), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("在右侧快速查看大图与判断依据")
                    .accessibilityLabel("放大预览 \(asset.name)")
                    if asset.placeIsInferred {
                        Text("推断")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color.blue, in: RoundedRectangle(cornerRadius: 4))
                            .help(asset.placeInferenceNote ?? "无定位，按拍摄时间推断")
                    }
                    Spacer(minLength: 0)
                }
                .padding(5)
            }
            .overlay(alignment: .topTrailing) {
                Button { toggle() } label: {
                    ZStack {
                        Circle().fill(selected ? Color.accentColor : Color.white.opacity(0.85))
                            .frame(width: 20, height: 20)
                            .shadow(color: Color.black.opacity(0.22), radius: 2, y: 1)
                        if selected {
                            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        } else {
                            Circle().strokeBorder(Color.black.opacity(0.2), lineWidth: 1).frame(width: 20, height: 20)
                        }
                    }
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .accessibilityLabel("\(selected ? "取消选择" : "选择")\(asset.name)")
            }
            .overlay(alignment: .bottomLeading) {
                if asset.kind == .video || asset.fileIDs.count == 2 {
                    Label(asset.fileIDs.count == 2 ? "实况" : "视频", systemImage: asset.fileIDs.count == 2 ? "livephoto" : "play.fill")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4))
                        .padding(5)
                        .allowsHitTesting(false)
                }
            }

            HStack(spacing: 4) {
                Circle().fill(originDotColor).frame(width: 5, height: 5)
                Text(asset.name)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(asset.name)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5)
            .padding(.bottom, 6)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(selected ? Color.accentColor : Color(nsColor: .separatorColor).opacity(0.4),
                              lineWidth: selected ? 2 : 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .onTapGesture { toggle() }
    }
}
