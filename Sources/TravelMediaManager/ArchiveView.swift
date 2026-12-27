import AppKit
import SwiftUI
import TravelArchiveCore

struct ArchiveView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var phone: IPhoneSource
    @State private var expandedGroupIDs = Set<String>()
    @State private var cityFilter = ""
    @State private var showAllBlockingIssues = false
    @State private var showInfoIssues = false

    init(model: AppModel) {
        self.model = model
        self.phone = model.phone
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    if model.hasDeviceSelection {
                        compactSettings
                        HStack(alignment: .top, spacing: 20) {
                            locationSelection.frame(maxWidth: .infinity, alignment: .topLeading)
                            preview.frame(width: 324, alignment: .topLeading)
                        }
                    } else {
                        HStack(alignment: .top, spacing: 20) {
                            inputFields.frame(maxWidth: .infinity, alignment: .topLeading)
                            preview.frame(width: 324, alignment: .topLeading)
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            Divider()
            footer
                .padding(.horizontal, 24)
                .padding(.vertical, 13)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, Locale(identifier: "zh_CN"))
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.hasDeviceSelection ? "选择要导入的城市" : "导入旅行素材")
                    .font(.system(size: 22, weight: .semibold))
                Text(model.hasDeviceSelection
                     ? "勾选城市卡片即可整城导入；展开可逐个核对。无定位的照片会按拍摄时间归入邻近城市。"
                     : "连接 iPhone，按日期和城市挑选原片，复制到 Mac 或移动硬盘。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if model.hasDeviceSelection, model.inferredPlaceCount > 0 {
                Label("已按时间推断 \(model.inferredPlaceCount) 项无定位素材", systemImage: "location.slash")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.blue)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.blue.opacity(0.1), in: Capsule())
            }
        }
    }

    private var compactSettings: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 16) {
                Divider()
                inputFieldsInner
            }
            .padding(.top, 4)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "slider.horizontal.3").foregroundStyle(Color.accentColor)
                Text("\(model.travelName) · \(CaptureDay(date: model.startDate).description) 至 \(CaptureDay(date: model.endDate).description)")
                    .font(.system(size: 13, weight: .medium))
                Text("保存到：\(model.destinationURL?.path ?? "未选择")")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(cardFill, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(cardBorder))
    }

    private var inputFields: some View {
        VStack(alignment: .leading, spacing: 18) {
            inputFieldsInner
        }
        .padding(18)
        .background(cardFill, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(cardBorder))
    }

    private var inputFieldsInner: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                fieldLabel("旅行名称")
                TextField("例如：川西自驾", text: $model.travelName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 14))
                    .controlSize(.large)
                    .accessibilityLabel("旅行名称")
            }
            HStack(alignment: .top, spacing: 16) {
                dateField("开始日期", date: $model.startDate)
                dateField("结束日期", date: $model.endDate)
            }
            VStack(alignment: .leading, spacing: 9) {
                fieldLabel("素材来源")
                Picker("素材来源类型", selection: $model.sourceKind) {
                    ForEach(AppModel.SourceKind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if model.sourceKind == .folder {
                    folderField(title: "素材文件夹", url: model.sourceURL, symbol: "camera", emptyLabel: "选择素材文件夹…", isSource: true)
                    folderSourceInfoCard
                } else {
                    phoneFields
                }
            }
            folderField(title: "保存到", url: model.destinationURL, symbol: "folder", emptyLabel: "选择保存位置…", isSource: false)
            Text(model.inputHint)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(model.isBusy)
    }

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
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(cardBorder))
        }
    }

    private var infoSiblingsEmpty: Bool { model.sourceInspection?.siblingCameraVolumes.isEmpty ?? true }

    private var phoneFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "iphone").font(.system(size: 20)).foregroundStyle(Color.accentColor)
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
                .frame(maxWidth: .infinity)
                .disabled(phone.devices.isEmpty)
                Button("查找设备") { model.findPhones() }
            }
            HStack(alignment: .top, spacing: 6) {
                Circle()
                    .fill(phone.isReady ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                    .padding(.top, 5)
                Text(phone.statusMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                fieldLabel("旅行拍摄时区")
                Picker("旅行拍摄时区", selection: $model.timeZoneIdentifier) {
                    ForEach(Self.timeZoneChoices, id: \.identifier) { choice in
                        Text(choice.label).tag(choice.identifier)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            DisclosureGroup("扫描、定位与隐私说明") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("只读取相册公开的照片和视频主列表，先按目录日期预筛，再核对旅行日期附近的拍摄元数据。保持手机解锁亮屏、不要使用 iPhone 镜像。")
                    Text("无定位素材会按拍摄时间参考前后 12 小时内（前后同城可放宽）的有定位素材归入城市；仍无法判断的留在“位置未知”。")
                    Text("城市默认用内置离线城市库离线匹配，不联网；原片通过数据线复制，不主动从 iCloud 下载。")
                    Toggle("离线城市库未命中时联网查询（向 Apple 发送坐标）", isOn: Binding(
                        get: { phone.allowsNetworkGeocoding },
                        set: { phone.allowsNetworkGeocoding = $0 }
                    ))
                    .font(.system(size: 11.5))
                    .toggleStyle(.checkbox)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            }
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(cardBorder))
    }

    private var locationSelection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text("城市与地区")
                    .font(.system(size: 15, weight: .semibold))
                Text("已选 \(model.selectedAssetCount) / \(model.matchedAssetCount) 项")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer(minLength: 0)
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
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(width: 150)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(cardBorder))
            }

            HStack(spacing: 8) {
                Button { model.selectAllCapturedHere() } label: {
                    Label("一键选本机拍摄（\(model.capturedHereCount)）", systemImage: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                }
                .disabled(model.capturedHereCount == 0)
                .help("选中所有城市及位置未知中判定为本机拍摄的素材")
                Button("清空勾选") { model.clearSelection() }
                    .font(.system(size: 12))
                    .disabled(!model.hasPlaceSelection)
                Spacer(minLength: 0)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            Text("勾选框默认只选该城「本机拍摄」的素材（不含已排除、待确认）；「全选本城」才会选全部。展开可看缩略图，点左上角放大镜看大图核对推断是否正确。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if model.matchedAssetCount == 0 {
                VStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle.angled").font(.system(size: 28)).foregroundStyle(.secondary)
                    Text("这个日期范围内没有可导入的素材，可修改上方旅行日期后重新扫描。")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            } else {
                ForEach(filteredKnownGroups) { group in
                    locationCard(group)
                }
                if !filteredUnknownGroups.isEmpty {
                    ForEach(filteredUnknownGroups) { group in
                        locationCard(group)
                    }
                }
                if filteredKnownGroups.isEmpty && filteredUnknownGroups.isEmpty {
                    Text("没有名称包含“\(cityFilter)”的城市。")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .padding(12)
                }
            }
        }
        .disabled(model.phase != .ready)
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

    private func toggleAllInGroup(_ group: DevicePlaceGroup) {
        model.toggleAllInGroup(group.id)
    }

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

    private func locationCard(_ group: DevicePlaceGroup) -> some View {
        let selected = model.selectedCount(in: group)
        let total = group.assets.count
        let allSelected = total > 0 && selected == total
        let capturedIDs = Set(group.assets.filter { $0.origin.verdict == .capturedHere }.map(\.id))
        let capturedCount = capturedIDs.count
        let capturedSelected = group.assets.filter { capturedIDs.contains($0.id) && model.isAssetSelected($0.id, in: group) }.count
        let exactCapturedOnly = capturedCount > 0 && capturedSelected == capturedCount && selected == capturedCount
        let isExpanded = expandedGroupIDs.contains(group.id)
        let inferredCount = group.assets.filter(\.placeIsInferred).count
        let checkboxIcon = selected == 0 ? "square" : (exactCapturedOnly ? "checkmark.square.fill" : "minus.square.fill")

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button { model.toggleGroupCapturedHere(group.id) } label: {
                    Image(systemName: checkboxIcon)
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(selected == 0 ? Color.secondary.opacity(0.65) : Color.accentColor)
                        .frame(width: 24, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(capturedCount == 0)
                .help("勾选此城市判定为「本机拍摄」的 \(capturedCount) 项素材（不含已排除和待确认）")
                .accessibilityLabel("\(exactCapturedOnly ? "取消选择" : "选择")\(cityTitle(group))本机拍摄素材")

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Text(cityTitle(group))
                            .font(.system(size: 14.5, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if inferredCount > 0 {
                            Text("推断 \(inferredCount)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Color.blue)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.12), in: Capsule())
                                .help("其中 \(inferredCount) 项没有定位，按拍摄时间参考邻近有定位素材归入此城市")
                        }
                    }
                    HStack(spacing: 6) {
                        if let crumb = cityBreadcrumb(group) {
                            Text(crumb).foregroundStyle(.secondary)
                        }
                        Text(model.originSummary(in: group)).foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                if !isExpanded && total > 0 {
                    HStack(spacing: 4) {
                        ForEach(Array(group.assets.prefix(4))) { asset in
                            AssetThumbnailImage(model: model, assetID: asset.id, pixelSize: 160, cornerRadius: 5,
                                                placeholderSymbol: asset.kind == .video ? "video" : "photo")
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.black.opacity(0.06)))
                        }
                    }
                }

                Text("\(selected)/\(total)")
                    .font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                    .frame(minWidth: 46, alignment: .trailing)
                Button(allSelected ? "取消全选" : "全选本城") { toggleAllInGroup(group) }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.accentColor)
                    .help("选择此城全部 \(total) 项素材（含已排除和待确认），或全部取消")
                Button {
                    if isExpanded { expandedGroupIDs.remove(group.id) } else { expandedGroupIDs.insert(group.id) }
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded ? "收起缩略图网格" : "展开查看缩略图核对")
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 11)

            if isExpanded {
                Divider().padding(.horizontal, 13)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Button("只选本机拍摄（\(model.capturedHereCount(in: group))）") { model.selectCapturedHere(in: group.id) }
                            .disabled(model.capturedHereCount(in: group) == 0)
                        Button("全选本城（含排除）") {
                            if group.isUnknown { model.selectUnknownGroup(group.id, selected: true) }
                            else { model.selectLocation(group.id, selected: true) }
                        }
                        Button("全不选") {
                            if group.isUnknown { model.selectUnknownGroup(group.id, selected: false) }
                            else { model.selectLocation(group.id, selected: false) }
                        }
                        Spacer()
                        Text("点小图选/取消，点左上角放大镜看大图")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11.5))
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
                    assetGrid(in: group, assets: group.assets.filter { $0.origin.verdict != .excluded })
                    let excluded = group.assets.filter { $0.origin.verdict == .excluded }
                    if !excluded.isEmpty {
                        DisclosureGroup {
                            assetGrid(in: group, assets: excluded)
                                .padding(.top, 8)
                        } label: {
                            Text("已排除 \(excluded.count) 项（多为下载、截图或无拍摄参数）· 展开可看图核对并手动勾选")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 11)
            }
        }
        .background(cardFill, in: RoundedRectangle(cornerRadius: 11))
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(selected > 0 ? Color.accentColor.opacity(0.45) : cardBorder, lineWidth: selected > 0 ? 1.3 : 1)
        )
    }

    private func assetGrid(in group: DevicePlaceGroup, assets: [DeviceTravelAsset]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 128, maximum: 164), spacing: 10)], alignment: .leading, spacing: 10) {
            ForEach(assets) { asset in
                AssetThumbnailCard(model: model, group: group, asset: asset)
            }
        }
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

    private var cardFill: Color { Color(nsColor: .controlBackgroundColor) }
    private var cardBorder: Color { Color(nsColor: .separatorColor).opacity(0.45) }

    private func fieldLabel(_ title: String) -> some View {
        Text(title).font(.system(size: 12.5, weight: .medium))
    }

    private func dateField(_ title: String, date: Binding<Date>) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            fieldLabel(title)
            DatePicker(title, selection: date, displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.field)
                .controlSize(.large)
                .accessibilityLabel(title)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func folderField(title: String, url: URL?, symbol: String, emptyLabel: String, isSource: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            fieldLabel(title)
            Button { model.chooseFolder(isSource: isSource) } label: {
                HStack(spacing: 10) {
                    Image(systemName: symbol)
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(url?.lastPathComponent ?? emptyLabel)
                            .font(.system(size: 13, weight: url == nil ? .regular : .medium))
                            .lineLimit(1)
                        if let url {
                            Text(url.path)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(url == nil ? "选择…" : "更改…")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.accentColor)
                }
                .padding(11)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(cardBorder))
                .contentShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help(url?.path ?? emptyLabel)
            .accessibilityLabel("\(title)：\(url?.path ?? "未选择")，\(url == nil ? "选择文件夹" : "更改文件夹")")
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("导入预览").font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(model.statusLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(statusColor.opacity(0.12), in: Capsule())
            }
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 20))
                    .foregroundStyle(Color.accentColor)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.folderName)
                        .font(.system(size: 13, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    Text(model.destinationURL?.path ?? "选择保存位置后，在其中新建此文件夹")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
            Divider()
            if model.sourceKind == .iphone {
                VStack(alignment: .leading, spacing: 6) {
                    fieldLabel("实况照片")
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
            HStack(alignment: .firstTextBaseline) {
                Text(model.preview.map { String($0.assetCount ?? $0.fileCount) } ?? "0")
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(model.sourceKind == .iphone ? "项素材" : "个文件").foregroundStyle(.secondary).font(.system(size: 12))
                Spacer()
                Text(model.preview.map { Self.byteCount($0.totalBytes) } ?? "0 KB")
                    .font(.system(size: 15, weight: .medium))
                    .monospacedDigit()
            }
            if model.sourceKind == .iphone {
                Text("照片 \(model.preview?.count(.photo) ?? 0) 项 · 视频 \(model.preview?.count(.video) ?? 0) 项 · 共 \(model.preview?.fileCount ?? 0) 个文件")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    mediaRow(.video, symbol: "video")
                    mediaRow(.photo, symbol: "photo")
                    mediaRow(.audio, symbol: "music.note")
                }
            }

            if let resume = model.resumeStatus {
                Label("可继续上次未完成的导入（已校验 \(resume.completedFiles) / \(resume.totalFiles) 个文件）", systemImage: "arrow.clockwise.circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            previewStatusArea

            if model.isBusy { progressView }
            if model.phase == .succeeded, let result = model.result {
                VStack(alignment: .leading, spacing: 8) {
                    Label("已导入并校验 \(result.fileCount) 个文件", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.green).font(.system(size: 12.5, weight: .medium))
                    Button("在 Finder 中打开") { model.openResult() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(18)
        .background(cardFill, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(cardBorder))
    }

    @ViewBuilder
    private var previewStatusArea: some View {
        let blocking = (model.preview?.issues ?? []).filter(\.isBlocking)
        let info = (model.preview?.issues ?? []).filter { !$0.isBlocking }
        if let message = model.errorMessage, !message.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Label(model.phase == .cancelled ? "已取消" : "需要处理", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(model.phase == .cancelled ? Color.secondary : Color.red)
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(model.phase == .cancelled ? Color.secondary : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((model.phase == .cancelled ? Color.gray : Color.red).opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }

        if !blocking.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("有 \(blocking.count) 个问题阻止导入", systemImage: "xmark.octagon.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.red)
                let shown = showAllBlockingIssues ? blocking : Array(blocking.prefix(3))
                ForEach(shown) { issue in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(issue.name).font(.system(size: 11, weight: .medium)).lineLimit(2)
                        Text(issue.message).font(.system(size: 10.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if issue.id != shown.last?.id { Divider() }
                }
                if blocking.count > 3 {
                    Button(showAllBlockingIssues ? "收起问题列表" : "查看全部 \(blocking.count) 个问题") {
                        showAllBlockingIssues.toggle()
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.accentColor)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        } else if model.preview != nil && model.preview?.fileCount == 0 {
            Text(model.hasDeviceSelection
                 ? (model.hasPlaceSelection ? "当前勾选没有可导入的文件，可展开城市核对排除项。" : "勾选左侧城市卡片即可选择整城素材，无需展开。")
                 : "没有匹配当前日期范围的素材。")
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if model.preview?.canArchive == true {
            Text(previewReadyNote)
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        if !info.isEmpty {
            DisclosureGroup(isExpanded: $showInfoIssues) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(info.prefix(40))) { issue in
                        VStack(alignment: .leading, spacing: 2) {
                            if !issue.name.isEmpty {
                                Text(issue.name).font(.system(size: 10.5, weight: .medium))
                            }
                            Text(issue.message).font(.system(size: 10.5)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if info.count > 40 {
                        Text("其余 \(info.count - 40) 条同类元数据提示从略")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 4)
            } label: {
                Text("查看 \(info.count) 条提示（不阻止导入）")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private var previewReadyNote: String {
        let renameNote = (model.preview?.issues ?? []).first { $0.id == "selection:renamed-duplicates" }
        let base = "已准备好导入，只复制原件、不修改手机内容。"
        return renameNote != nil ? base + "同名文件会自动加序号区分。" : base
    }

    private func mediaRow(_ kind: MediaKind, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            Text(kind.label)
            Spacer()
            Text(model.preview.map { "\($0.count(kind)) 个" } ?? "—").monospacedDigit()
        }
        .font(.system(size: 12))
    }

    @ViewBuilder
    private var progressView: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.phase == .scanning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(model.isCancelling ? "正在停止扫描…" : "正在检查日期和位置…")
                        .font(.system(size: 12))
                }
                if let value = model.scanProgress {
                    Text(value.currentFile).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                }
                Text(model.sourceKind == .iphone ? "保持 iPhone 解锁亮屏并连接数据线。" : "正在核对文件拍摄日期与元数据，请稍候。")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                let value = model.archiveProgress
                ProgressView(value: value?.fraction ?? 0)
                    .accessibilityLabel("导入进度")
                HStack {
                    Text(model.isCancelling ? "正在安全停止…" : (value?.stage == .verifying ? "第二步：本地校验" : "第一步：复制素材"))
                    Spacer()
                    Text("已校验 \(model.completedFiles) / \(model.preview?.fileCount ?? 0)")
                        .monospacedDigit()
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                if value?.stage != .verifying, model.archiveTotalCopyBytes > 0 {
                    HStack(spacing: 8) {
                        Text("已复制 \(Self.byteCount(model.archiveCopiedBytes)) / \(Self.byteCount(model.archiveTotalCopyBytes))")
                            .font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                        Spacer()
                        if let speed = model.archiveCopySpeedMBps, speed > 0 {
                            Text(String(format: "%.1f MB/s", speed))
                                .font(.system(size: 11.5, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(Color.accentColor)
                            let remainingSeconds = Double(max(0, model.archiveTotalCopyBytes - model.archiveCopiedBytes)) / (speed * 1_048_576)
                            if remainingSeconds.isFinite, remainingSeconds < 86400 {
                                Text("约剩 \(Self.durationText(remainingSeconds))")
                                    .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                } else if value?.stage == .verifying {
                    Text("复制已全部完成，正在本地高速校验副本完整性。")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if let value {
                    Text(value.currentFile).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .padding(10)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Label("仅复制素材，手机原文件保持不变", systemImage: "checkmark.shield")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            if let reason = model.importBlockedReason {
                Text(reason)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if model.isBusy {
                Button(model.isCancelling ? "正在取消…" : "取消任务") { model.cancel() }
                    .disabled(model.isCancelling)
                    .controlSize(.large)
            } else {
                if model.resultURL != nil && model.phase != .succeeded {
                    Button("在 Finder 中打开") { model.openResult() }
                        .controlSize(.large)
                }
                if model.resumeStatus != nil, model.phase == .ready {
                    Button("放弃断点") { model.discardResume() }
                        .controlSize(.large)
                }
                if model.preview == nil {
                    primaryButton(title: "扫描素材", enabled: model.canScan) { model.scan() }
                } else {
                    Button("重新扫描") { model.scan() }
                        .disabled(!model.canScan)
                        .controlSize(.large)
                    primaryButton(title: model.resumeStatus != nil ? "继续导入" : "导入所选素材", enabled: model.canArchive) { model.archive() }
                }
            }
        }
    }

    /// Custom-drawn pill so text stays legible white in both enabled and
    /// not-yet-ready states (AppKit's disabled borderedProminent label fades
    /// to near-invisible on macOS, making the import button look missing).
    private func primaryButton(title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            guard enabled else { return }
            action()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 16)
                .frame(minWidth: 124, minHeight: 32)
                .background(enabled ? Color.accentColor : Color.accentColor.opacity(0.35),
                            in: RoundedRectangle(cornerRadius: 7))
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .help(model.importBlockedReason ?? title)
    }

    private var statusColor: Color {
        switch model.phase {
        case .succeeded: return .green
        case .failed: return .red
        case .archiving, .scanning: return .accentColor
        case .ready: return model.canArchive ? .blue : .orange
        default: return .secondary
        }
    }

    private static func byteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private static func durationText(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "\(max(1, Int(seconds.rounded()))) 秒" }
        let mins = Int((seconds / 60).rounded())
        if mins < 60 { return "\(max(1, mins)) 分钟" }
        return "\(mins / 60) 小时 \(mins % 60) 分"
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
                Rectangle().fill(darkBackdrop ? Color.black.opacity(0.85) : Color.gray.opacity(0.14))
                Image(systemName: placeholderSymbol)
                    .font(.system(size: darkBackdrop ? 28 : 15))
                    .foregroundStyle(darkBackdrop ? Color.white.opacity(0.35) : Color.secondary.opacity(0.6))
            }
        }
        .task(id: ThumbTaskKey(assetID: assetID, size: pixelSize,
                               ready: model.phase == .ready && !model.isBusy)) {
            image = await model.thumbnail(forAssetID: assetID, maxPixelSize: pixelSize)
        }
    }
}

/// Thumbnail card with tap-to-select and a magnifier popover for full preview
/// and metadata review (origin reason, inference note, location presence).
private struct AssetThumbnailCard: View {
    let model: AppModel
    let group: DevicePlaceGroup
    let asset: DeviceTravelAsset

    @State private var showPreview = false

    private var selected: Bool { model.isAssetSelected(asset.id, in: group) }

    private func toggle() {
        if group.isUnknown { model.selectUnknownAsset(asset.id, selected: !selected) }
        else { model.selectKnownAsset(asset.id, in: group.id, selected: !selected) }
    }

    private var originShort: String {
        switch asset.origin.verdict {
        case .capturedHere: return "本机"
        case .needsReview: return "待确认"
        case .excluded: return "已排除"
        }
    }

    private var originColor: Color {
        switch asset.origin.verdict {
        case .capturedHere: return .green
        case .needsReview: return .orange
        case .excluded: return .secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack {
                AssetThumbnailImage(model: model, assetID: asset.id, pixelSize: 160, cornerRadius: 6,
                                    placeholderSymbol: asset.kind == .video ? "video" : "photo")
            }
            .frame(maxWidth: .infinity)
            .frame(height: 94)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { toggle() }
            .overlay(alignment: .top) {
                HStack(spacing: 0) {
                    Button { showPreview = true } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 21, height: 21)
                            .background(Color.black.opacity(0.5), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("放大预览并查看判断依据")
                    .accessibilityLabel("放大预览 \(asset.name)")
                    Spacer(minLength: 0)
                    Button { toggle() } label: {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(selected ? Color.accentColor : Color.white)
                            .shadow(color: Color.black.opacity(0.35), radius: 1.5, y: 1)
                            .frame(width: 26, height: 26)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(selected ? "取消选择" : "选择")\(asset.name)")
                }
                .padding(5)
            }
            .overlay(alignment: .bottomLeading) {
                if asset.kind == .video || asset.fileIDs.count == 2 {
                    Label(asset.fileIDs.count == 2 ? "实况" : "视频", systemImage: asset.fileIDs.count == 2 ? "livephoto" : "play.fill")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color.black.opacity(0.5), in: Capsule())
                        .padding(5)
                        .allowsHitTesting(false)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(asset.name)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(asset.name)
                HStack(spacing: 4) {
                    Text(originShort)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(originColor)
                    if asset.placeIsInferred {
                        Text("推断")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Color.blue)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(Color.blue.opacity(0.12), in: Capsule())
                            .help(asset.placeInferenceNote ?? "无定位，按拍摄时间推断")
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 6)
        }
        .padding(.top, 0)
        .background(selected ? Color.accentColor.opacity(0.08) : Color(nsColor: .windowBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 8))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Color.accentColor.opacity(0.65) : Color(nsColor: .separatorColor).opacity(0.45)))
        .popover(isPresented: $showPreview, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    Rectangle().fill(Color.black.opacity(0.88))
                    AssetThumbnailImage(model: model, assetID: asset.id, pixelSize: 480, cornerRadius: 0,
                                        placeholderSymbol: asset.kind == .video ? "video" : "photo",
                                        fill: false, darkBackdrop: true)
                }
                .frame(width: 320, height: 260)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                Text(asset.name).font(.system(size: 13, weight: .semibold)).textSelection(.enabled)
                Text("\(asset.captureDay.description) · \(asset.kind == .photo && asset.fileIDs.count == 2 ? "实况照片（2 个文件）" : asset.kind.label)\(asset.coordinate == nil ? " · 无 GPS" : " · 有 GPS")")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 4) {
                    Text(asset.origin.verdict.label).font(.system(size: 11, weight: .medium)).foregroundStyle(originColor)
                    Text(asset.origin.reason).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.gray.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))

                if asset.placeIsInferred {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("按时间推断城市").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.blue)
                        Text(asset.placeInferenceNote ?? "无定位，参考前后有定位素材的拍摄时间归入此城市")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                }

                HStack {
                    Button(selected ? "取消选择此项" : "选择此项") { toggle() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                    Button("关闭") { showPreview = false }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                }
            }
            .padding(14)
            .frame(width: 348)
        }
    }
}
