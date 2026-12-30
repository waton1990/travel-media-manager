# Mac App Store 提交材料草稿

本文件对应 **0.3.4 / build 20** 的本地修改，不表示已上传、通过审核或公开上架。发送审核说明前须以最终包审计、真机验收结果和后台实际文案核对下文。

## 2026-12-30 准备状态

| 项目 | 状态 |
| --- | --- |
| 上一份提交 | 0.3.2 build 12 于 2026-10-28 15:24 中国时间提交；2026-11-16 因 Guideline 2.4.5(i) 拒绝。Apple 不授予访问 `/private/var/run/usbmuxd` 的临时 SBPL 例外。 |
| build 13 迁移 | 移除旧 USB socket／内部照片数据库通道，改用 ImageCaptureCore 公开接口；最低 macOS 14。最终签名包仍需审计，不能沿用 build 12 包结论。 |
| build 14 增补 | 新增仅依据公开拍摄元数据（EXIF／QuickTime 的相机厂牌、型号、镜头与曝光参数）在本机推断的“本机拍摄／待确认／已排除”来源参考筛选；不读取内部数据库，不新增权限、描述文件项或网络请求。判定可逐项覆盖，不阻止手动选择。 |
| build 15 增补 | 新增断点续传（旅行目录内隐藏断点记录与未完成分片，重扫同选择可继续或放弃断点）、常见相机 RAW／运动相机视频扩展名、内置全球离线城市库（GeoNames cities500 约 23.8 万个地点 + Unicode CLDR 国名，覆盖 246 个国家／地区；默认本机匹配不联网；iPhone 可选联网补查，默认关闭）。新增离线城市文本资源（约 8.7 MB），不新增沙盒权限、不打包第三方可执行库。 |
| build 16 增补 | iPhone 目录收集改为公开 `mediaFiles` 照片／视频主列表加直接照片／视频伴随组件，不再递归扫描全部内部伴随项；先按公开目录 `creationDate`（前后各 7 天跨时区余量）预筛，只读取旅行日期附近的拍摄元数据。扫描中手机新增无关文件不再作废整次扫描；单文件元数据失败／超时只重试一次并回退公开目录日期；设备浏览器单例终身复用，关闭会话或异常只重置本地状态。不新增权限或网络请求。 |
| build 17 增补 | 城市卡片左侧勾选框直接选择整城素材（只含“本机拍摄”），右侧按钮为“全选本城／取消全选”（含已排除与待确认）；新增“一键选本机拍摄”“全选城市”“清空勾选”与城市名筛选，“位置未知”同样支持整组勾选。跨城市／跨日期同名文件不再阻止导入，落盘前自动加 `-2`、`-3` 序号（实况照片与配套视频共享文件名主干）；主按钮统一为“导入所选素材”，不可导入时在按钮旁显示原因。无定位或离线城市库未命中的素材先在本机按拍摄时间参考前后有定位的非排除项素材推断城市（同城 36 小时内直接归入，否则取 12 小时内更近一侧，超出窗口留在“位置未知”），保留原始无坐标并标“按时间推断”。默认窗口 1100×780。不新增权限或网络请求。 |
| build 18 增补 | 通过公开 `ICCameraFile` 缩略图接口读取设备提供的预览数据（内嵌或标准 EXIF 缩略图），不下载原片、最多 2 个并发、扫描／导入期间暂停新请求，缩略图仅存内存且读取失败不影响归档；城市卡片折叠态显示前 4 张缩略图，展开为缩略图网格，点缩略图切换选择，点放大镜看大图及文件名、日期、来源判断理由、推断依据与有无 GPS。非标准 `relatedUUID` 关联（如 `IMG_E0957` 编辑副本、一对多、关联指向组外、关联标识异常）改为按各文件自身拍摄日期作为普通独立照片／视频列出并可自由勾选；0 字节或非法文件名跳过并给非阻止提示；只有标准“一张照片＋一段视频”组合才按实况照片处理并校验配对标识。城市勾选框只选该组“本机拍摄”素材；只连接一台 USB iPhone 时自动选中。 |
| build 19 增补 | 选择文件夹后立刻在来源卡显示该来源实际媒体文件数、总大小与被忽略 LRF 数量／空间（仅目录 stat，不读元数据）；自动检测 `/Volumes` 下其他含 `DCIM`／`DJI` 的相机存储卷（如机身存储与 SD 卡双卷），提示“另有存储卷未选”并提供一键改选；选择目录默认打开上次来源的上一级目录。复制进度显示“已复制 X / Y GB”、实时 MB/s 与预计剩余时间；断点记录落盘间隔 8 MB→256 MB（取消／出错仍精确保存当前字节偏移），SHA-256 改用零拷贝视图；界面明确 LRF 为 DJI 低清代理视频（非 LUT）并显示忽略数量。不新增权限或第三方组件。 |
| build 20 增补 | 全新 macOS 三栏界面：左侧步骤栏＋本地“最近导入”（最多 6 条文件夹名与路径存于本机 UserDefaults，不上传）／底部来源图例，右侧固定导入预览／快速查看检查器，主窗口默认 1240×800。城市卡片改为封面缩略图卡片，点击封面或城市名进入独立城市详情页（左侧城市快速切换、按拍摄时间排序、已排除折叠区），点缩略图左上角放大镜在右侧「快速查看」显示大图与判断依据（替代原弹出式大图）。扫描与复制／校验改为居中模态进度面板（圆环百分比、阶段、速度与剩余时间、取消按钮）；导入完成／失败／取消弹结果摘要面板（在 Finder 中打开／完成）。更换墨绿新应用图标（文件夹＋照片卡＋橙色导入箭头）。归档逻辑、权限与包资源清单不变。不新增权限或第三方组件。 |
| 产品边界 | 来源分级是参考建议而非 Apple 官方“由我拍摄”分类：缺少相机拍摄信息的照片（通常为保存、下载或截屏）或拍摄设备与主力机型不同的素材默认放入“已排除”折叠区，仍可展开手动勾选；信息不足时列入“待确认”。城市卡片左侧勾选框只选该组“本机拍摄”项，右侧“全选本城”才包含已排除与待确认项。城市优先用内置离线城市库按坐标本机匹配；无定位或离线未命中的素材先按拍摄时间参考邻近有定位素材推断城市（标“按时间推断”，保留无坐标，可取消）；仍无法推断的留在“位置未知”。iPhone 来源可手动开启联网补查（仅发送离线库未命中的坐标给 Apple）。 |
| 连接流程 | 从扫描到选择和归档保持同一公开会话；所选素材被移除、改名或断线时使当前计划失效并要求重新扫描（扫描期间新增无关文件只给非阻止提示）；取消可结束读取。 |
| 真机验收 | build 13（2026-11-17）在一套设备上完成日期筛选、“位置未知”逐项选择及完整实况 3 文件／仅静态 2 文件的小样本导出，新文件与既有本地基线逐字节一致。build 16／18（2026-12-23）在同一类设备上核对扫描、来源判定、城市分组、缩略图显示与城市勾选：选定 3 天范围约 3 秒返回 27 项素材／43 个文件；选定 7 天范围约 1.6 秒返回 469 项，全选后无阻止问题、准备阶段通过；界面中大坂 75/87 勾选正确、缩略图网格渲染正常、导入按钮可用（该轮未点击导入落盘）。build 14～19 的完整导入落盘、断点续传、RAW 元数据、离线城市匹配准确性与按时间推断效果仍未完成真机验证。 |
| 签名与打包 | 2026-12-30 离线检查 318 项（核心 162、AppModel 90、地点解析 29、打包 37）与公开源码检查（89 个文件）通过；按 `build-store-app.sh` 相同步骤生成 Developer ID 沙盒候选并通过 `verify-store-app.py`；该沙盒候选已在本机实际启动（`lsappinfo` 确认 sandboxed、Version 20、窗口与 Dock 新图标正常）。用 `package-store-distribution.py` 与 3rd Party Mac Developer Application／Installer 证书生成 `outputs/store-distribution/0.3.4-build20/TravelMediaManager-0.3.4-build20-MacAppStore.pkg`（SHA-256 `86694a3d…6b046a`，本地校验通过，未上传）。商店签名包尚未完成完整 iPhone 导入落盘真机验收。 |
| 已有后台资料 | build 12 时已保存“未收集数据”、4+、内容版权 No 和两张文件夹来源截图；后台描述、审核说明、隐私政策页面和截图尚未更新到 build 20，未声称已更新后台。注意后台 Review Notes 上限为 4000 字符，请使用下方“直接粘贴版”（或导出文件 `ReviewNotes-EN.txt`），不要直接粘贴详细参考长版。 |
| 许可与打包 | 主应用仅使用 Apple 系统框架，不分发旧 Python USB 运行库；保留本项目 GPL 许可与通知。最终包仍须核对无旧运行库及第三方二进制残留。 |

现有后台两张商店截图来自 build 12 时期的文件夹来源流程，提交前须替换。本地已准备好 5 张基于新版真实 SwiftUI 界面渲染（2560×1600、虚构演示数据）的截图：`outputs/store-distribution/0.3.4-build20/screenshots/` 下的 `01-trip-info`、`02-city-cards`、`03-city-detail-quicklook`、`04-import-progress`、`05-import-complete`；如需真实手机连接或真实导入结果截图，可在真机验收时另行替换补充。构建和验收记录见 [APP_STORE_BUILD.md](APP_STORE_BUILD.md)。

## 产品页面

- 名称：旅行素材管家
- 副标题：按日期和城市归档照片与视频
- 主要语言：简体中文
- 平台：macOS，最低 macOS 14
- 套装 ID：`io.github.waton1990.travel-media-manager`
- SKU：`travel-media-manager-macos`
- 主要类别：摄影
- 支持网址：<https://github.com/waton1990/travel-media-manager/issues>
- 隐私政策：<https://github.com/waton1990/travel-media-manager/blob/main/docs/PRIVACY.md>
- 关键词：旅行,照片,视频,归档,素材,整理,iPhone,实况照片,数据线
- 首发定价：免费，已由用户确认。
- 首发地区：排除欧盟 27 国，保留 148 个国家或地区，新增地区不自动加入；此前已由用户确认，实际可用性以当地要求和审核结果为准。

待最终包审计与后台核对后使用的商店描述草稿：

把一次旅行的照片、视频和音频，整理到一个新的旅行文件夹。

输入旅行名称和日期范围，选择素材来源与保存位置。旅行素材管家先显示匹配结果，在你确认后复制素材，源文件保持不变。

连接 iPhone 后，通过数据线扫描可读取的照片与视频。应用按拍摄日期筛选，用城市卡片列出本次旅行可能涉及的地点并显示缩略图；可直接勾选整座城市、一键“选本机拍摄”，或点击城市封面进入详情页在缩略图网格中逐项核对，点放大镜在右侧快速查看大图与判断依据。来源提示由公开拍摄元数据（相机型号、镜头与曝光参数等）在本机推断为“本机拍摄”“待确认”或“已排除”，用于减少同时间段保存、下载或截屏素材的干扰；它不是 Apple 官方分类，判定仅供参考，已排除项目仍可展开核对并手动勾选。城市卡片左侧勾选框只选“本机拍摄”的素材，卡片底部“全选本城”才会包含已排除与待确认项。

城市优先用内置全球离线城市库（GeoNames cities500，约 23.8 万个地点，覆盖 246 个国家／地区）按拍摄坐标本机匹配，不联网；没有定位或离线库未匹配的素材，会先在本机按拍摄时间参考前后有定位的素材推断城市，并标有“按时间推断”，可展开核对或取消；仍无法推断的列入“位置未知”，可由你逐项加入。iPhone 来源可手动开启“离线城市库未匹配时联网查询”，仅此时把未匹配的坐标交给 Apple 地理编码。

实况照片默认保存静态照片与配套短视频，也可以只保存静态照片；独立视频照常导入。不是标准“一张照片＋一段视频”组合的关联（如编辑副本）会按普通独立文件列出，可自由勾选。应用保留提供的文件名与格式，不转码。跨城市或跨日期出现同名文件时，会自动加 `-2`、`-3` 序号区分，不覆盖已有文件。

也支持从相机存储卡、外置磁盘和普通文件夹归档照片、视频和音频，包含常见相机 RAW（CR2、CR3、NEF、ARW、RAF、RW2、ORF、PEF、DNG、X3F 等）与运动相机／摄像机视频（MTS、M2TS、INSV、MXF、AVI、WebM 等），通过系统窗口选择来源与保存位置，无需手写路径。选择文件夹后会立刻显示该来源的媒体文件数与总大小，并忽略 LRF／LRV／THM／AAE 等代理或辅助文件（LRF 是 DJI 低清代理视频，不是调色文件）；运动相机的机身存储与 SD 卡同时挂载时会提示未选的其他存储卷，可一键切换。不覆盖、移动或删除源文件。

归档中断、失败或取消后，未完成内容以隐藏断点文件和分片保留；重新扫描并保持相同选择后可点击“继续归档”从断点恢复，也可“放弃断点”清理未完成分片。已校验完成的文件不会重复复制。复制时显示已复制大小、实时速度与预计剩余时间。

使用 iPhone 时请接线、解锁并信任 Mac，从扫描到导入结束保持连接。断线或所选素材被移除、改名后需要重新扫描。系统未提供的文件不可导入，应用不主动从 iCloud 下载。

## 审核说明草稿

以下仅为准备发送的英文 Review Notes，记录已完成的验收及其边界。**最终商店提交包尚未在真机运行，尚未上传或重新提交；本地文档尚未更新到后台。**

### 直接粘贴版（符合后台 4000 字符上限，当前 3773 字符）

下方纯文本也已单独导出为 `outputs/store-distribution/0.3.4-build20/ReviewNotes-EN.txt`，可直接复制到 App Store Connect 的 Review Notes。末段末尾保留了 build 20 完整导入仍在补测的诚实说明；真机补测完成后建议按实测结果改写最后一句。

```text
Travel Media Manager copies user-selected travel photos/videos into a new folder. It never modifies or deletes sources, needs no login, and requires macOS 14+.

Guideline 2.4.5(i) fix (rejection of build 12): the temporary SBPL exception for /private/var/run/usbmuxd is removed. iPhone access uses only public ImageCaptureCore APIs; it never accesses usbmuxd or the internal Photos database, and bundles no Python helper (one Mach-O). Sandbox entitlements: user-selected read/write, device.usb, photos-library, and network.client (only for an off-by-default geocoding switch). Output goes only into the user-chosen folder.

Test 1 - Folder import: click "文件夹" (Folder) in the toolbar. Enter a trip name and dates, pick source and destination folders, then click "扫描素材" (Scan). The source card shows media count, size and ignored LRF count (stat only). LRF is DJI low-res proxy video (not a LUT), ignored with LRV/THM/AAE. RAW and action-camera formats work; other /Volumes volumes with DCIM/DJI get a switch hint. Click "导入所选素材" (Import): a modal card shows %, Copy/Verify stage, GB copied, speed, time left and Cancel. Interrupted runs keep a hidden journal and partials in the travel folder; rescanning the same selection offers "继续导入" (Resume) or "放弃断点" (Discard). Duplicate names get -2/-3 suffixes; existing files are never overwritten.

Test 2 - iPhone import: connect via USB, unlock, trust Mac and allow prompts. If still restricted, open Photos on iPhone and complete system authentication (Face ID stays on). Choose "iPhone" in the toolbar, click "查找设备" (Find Devices; one USB iPhone auto-selects). Enter name, dates, time zone and destination, then click "扫描素材". Keep phone unlocked and connected. Scanning prefilters catalog creation dates (+/-7 days) and reads metadata only near trip dates. City cards show cover thumbnails; nothing is selected by default. Card checkbox = "captured here" only; "全选本城" = whole city (includes excluded/review). "一键选本机拍摄", "全选城市", "清空勾选" and name filter are provided. Tap a cover or city name for detail view: thumbnail grid, city switcher, sort-by-time and collapsed Excluded section. Tap thumbnails to select; tap a magnifier for the right Quick Look inspector (preview, date, origin reason, GPS, inference). Live Photo mode ("完整实况" / "仅静态照片") switches without rescanning. A completion summary offers "在 Finder 中打开" (Open in Finder). Build 20 UI: three-column layout (left steps sidebar with local Recent Imports of max 6 folder names/paths in UserDefaults only, never uploaded), modal panels, new app icon. No new entitlements or binaries.

Thumbnails & Live Photos: thumbnails use public ICCameraFile preview data (no original download; max 2 concurrent; paused when busy; RAM cache only). Only 1-photo + 1-video groups are Live Photos (pairing verified after copy). Edited copies (IMG_E0957) list as independent files. Invalid/out-of-range dates skip the file without blocking others.

Origin hints & cities (on device): origin labels are advisory EXIF/QuickTime hints, not Apple's official classification; they never block selection. GPS matches a bundled GeoNames offline index locally (approximate, within 150 km). The opt-in switch sends only unmatched coordinates to Apple CLGeocoder, never media. Unlocated items use time-based inference (36 h same city, else nearer side within 12 h), marked "推断" and reversible; others stay in Unknown Location. No developer servers or tracking.

Device history (iPhone 18 Pro Max, iOS 27.0.1): Nov 17 (build 13) sample exported 3 files (complete) / 2 (still-only), byte-identical to baselines. Dec 23 (builds 16/18): scans of 27 and 469 items (~3 s / ~1.6 s), selection and thumbnails verified. Build 20 passed sandboxed launch checks; full import of build 20 is being re-verified.
```

### 详细参考版（11,000+ 字符，超过后台 4000 字符上限，仅供核对细节，勿整段粘贴）

Travel Media Manager is a macOS utility that copies user-selected travel media into a new user-selected folder. It does not modify or delete source media. There is no app account or login. This version requires macOS 14 or later.

This build addresses the Guideline 2.4.5(i) rejection of build 12. The temporary `com.apple.security.temporary-exception.sbpl` entitlement for `/private/var/run/usbmuxd` has been removed. The iPhone implementation uses Apple's public ImageCaptureCore APIs. The app does not access that socket and does not read the iPhone's internal Photos database. The old Python USB helper and its runtime are not included in this app.

For folder import: enter a trip name and inclusive date range, choose source and destination folders using the standard macOS open panel, choose the source folder, scan, review the results, and start archiving. The source card immediately shows the media file count, total size and ignored LRF count/size (plain directory metadata only). Supported photos, videos and audio require a usable capture date; common camera RAW and action-camera video extensions are included. LRF (DJI low-resolution proxy video, not a LUT file), LRV, THM, AAE and XMP files are ignored. If other mounted volumes under /Volumes contain `DCIM` or `DJI` folders (for example an action camera's built-in storage and SD card), the app shows a non-blocking hint that another camera volume is not selected and offers to switch. Interrupted, failed or cancelled archives keep a hidden resume journal and `.travelarchive-*.partial*` files inside the travel folder; after re-scanning with the same selection, "Continue Archive" resumes from verified bytes without re-copying completed files, or "Discard Resume" removes unfinished temp files and the journal.

Build 20 UI update: the main window (default 1240x800) now uses a three-column macOS layout with a left steps sidebar (Trip Info / Choose Media / Import & Verify), a center workspace and a fixed right inspector (Import Preview, or Quick Look when an asset is being inspected). On the city-selection screen, cities appear as cover-image cards; tapping a card's cover or name opens a dedicated city detail page with a left city switcher, sort-by-capture-time toggle, and thumbnail grid. Tapping a thumbnail toggles its selection; tapping the magnifier icon opens the Quick Look panel on the right with the larger preview, capture date, origin reasoning and time-inferred city note (replacing the previous popover). Scanning and importing run inside a centered modal progress card with a circular percentage indicator, Copy/Verify stage steps, copied size, transfer speed, estimated time remaining, current file and a Cancel button. A completion (or interrupted/failed) summary card offers "Open in Finder" and "Done". A "Recent Imports" sidebar section stores at most six recent destination folder names, paths and dates locally in the app's UserDefaults so the user can reopen results after dismissing the summary; this list is never uploaded and contains no photo content. Build 20 also replaces the app icon. None of these UI changes add sandbox entitlements, network endpoints or bundled binaries.

For iPhone import: connect an iPhone by USB, unlock it, trust the Mac, and allow the system's access prompts. If access is still reported as restricted after unlocking, open Photos on the iPhone, complete the normal system authentication if prompted, and retry scanning. This troubleshooting step does not require disabling Face ID or changing privacy protection settings. Select the iPhone source and find the device (a single USB iPhone is selected automatically). Enter the trip name, dates, travel time zone and destination. Scan. Scanning prefilters the public catalog by its creation date (with a ±7 day margin for time zones) and reads capture metadata only for assets near the trip dates; unrelated files added on the phone during a scan do not invalidate it. City cards show cover thumbnails. The checkbox on a city card selects only that city's "captured here" assets, while "Select whole city" at the bottom of the card also includes excluded and needs-review items. "Select captured here", "Select all cities", "Clear selection" and a city-name filter are available; "Unknown location" supports the same group selection. Tap a city cover or name to open its detail page and review the thumbnail grid; tap a thumbnail to toggle selection, or its magnifier icon to open the right-hand Quick Look panel with filename, capture date, origin reasoning and GPS availability. Nothing is selected by default.

Thumbnails: the app calls the public ImageCaptureCore thumbnail API (ICCameraFile thumbnail data), which returns the device-provided embedded or standard EXIF preview. No original file is downloaded to produce a thumbnail; at most two requests run concurrently, new thumbnail requests pause while scanning or importing, thumbnails are cached only in memory for the current app session, and a thumbnail failure never blocks selection or archiving. The app does not use private APIs for thumbnails.

Origin hints are computed on device from public camera metadata already provided by ImageCaptureCore (EXIF/QuickTime make, model, lens and exposure tags). Assets matching the dominant camera model in the selected date range are marked captured here; photos without camera capture tags (typically saved, downloaded or screenshots) or assets from a clearly different camera model are placed in a collapsed "excluded" section; insufficient or conflicting evidence is marked "needs review". These hints are advisory only, are not Apple's official "Taken by Me" classification, do not read any internal Photos database, are not uploaded, and never prevent manual selection; users can expand excluded items and tick any of them.

Non-standard associations: only a group with exactly one photo and one video under the same relation identifier, with no date conflict and complete required links, is treated as a Live Photo; complete-mode copies additionally verify pairing identifiers after copying. Other associations (for example edited copies named like IMG_E0957, one-to-many relations, or sidecars pointing outside the group) are listed as ordinary independent photos or videos filtered by each file's own capture date and can be selected freely. Files with missing or conflicting capture dates, or capture dates outside the selected range, are not included in the trip, but they no longer block selection or import of the remaining assets. Zero-byte or invalid-name entries are skipped with a non-blocking note.

Duplicate filenames across cities or dates no longer block import: files are saved with sequential `-2`, `-3` suffixes (a Live Photo and its companion keep the same filename stem); existing files are never overwritten.

Time-based city inference: assets without coordinates, or whose coordinates do not match the offline city index, are first assigned on device by capture time using nearby located, non-excluded assets. A same-city neighbour within 36 hours claims the asset; otherwise the nearer side within 12 hours is used (the earlier asset on a tie); beyond that window the asset stays under Unknown Location. Inferred assets keep their original empty coordinate and display a "Time-inferred" badge that can be reviewed or deselected. No network request or additional permission is involved.

Keep the iPhone unlocked and connected throughout scanning, selection and import. The app retains the same public device session. Disconnection, or removal or renaming of an asset in the current selection, invalidates the plan and requires a new scan; adding unrelated files gives a non-blocking note. Cancellation closes access.

Live Photos are selected as whole assets. Complete mode retains the still and companion video and verifies their pairing identifiers after copying; still-only mode omits the companion video. Independent videos remain eligible. The app requests original-format assets and does not transcode; this is not a claim that all system-exported files have been proven byte-identical to internal library originals.

The app runs in App Sandbox, uses public USB media access, and writes results only in the folder selected by the user. It does not install a privileged service. GPS coordinates are first matched locally against a bundled worldwide offline city index derived from GeoNames cities500 (about 238,000 places across 246 countries/territories; CC BY 4.0) and Unicode CLDR territory names; this lookup makes no network request. An off-by-default switch on the iPhone source, "Query network when the offline city index misses", lets the user opt in to sending unmatched coordinates to Apple's CLGeocoder for city names; media content is never sent for geocoding. Assets without coordinates, offline misses without the switch, or failed lookups are first handled by the on-device capture-time inference described above; assets that still cannot be placed remain under Unknown Location. The offline labels are approximate (nearest place within 150 km; populated places above roughly 500 residents or administrative seats are included; smaller villages are absent). No new sandbox entitlement or third-party executable library was added; only a text data resource is bundled. There are no developer-operated media servers, analytics, advertising or tracking SDKs.

Real-device checks: on November 17, 2026, a local sandboxed build with build 13 code was tested on macOS 27.2.1 with an iPhone 18 Pro Max on iOS 27.0.1. Date filtering and individual selection under Unknown Location completed; one Live Photo and one standalone video produced three files in complete mode and two in still-only mode, byte-identical (SHA-256) to the existing local baseline, with Apple's PHLivePhoto API loading the complete pair and AVFoundation reporting the videos playable. On December 23, 2026, builds 16/18 were checked on a real device for scanning, origin hints, city grouping, thumbnails and city selection: a 3-day range returned 27 assets / 43 files in about 3 seconds; a 7-day range returned 469 items in about 1.6 seconds, after which Select All produced no blocking issues and the prepare step passed; in the GUI, the city checkbox selected 75 of 87 items as expected, the thumbnail grid rendered, and the import button was enabled (the import was not started in that round).

This is a small sample on one device setup, not a claim of compatibility with every resource or system. Byte identity is relative to the existing local baseline; no internal iPhone database was read for this verification. Video playability checks were not full-frame decoding or complete human playback. Full imports with builds 14–20 code, physical disconnection, interrupted copying and resume, RAW metadata reading, offline city matching accuracy, time-inferred city results and extreme date boundaries remain unverified on-device. Build 20 has been launched locally in App Sandbox (window rendering and icon verified), but the store-distribution `.pkg` build 20 still requires a full on-device import run before submission.

## 重新提交前待完成

- 本地已完成（2026-12-30）：build 20 离线 318 项与公开源码检查（89 个文件）通过；按 `build-store-app.sh` 相同步骤得到 Developer ID 沙盒候选并通过 `verify-store-app.py`，且已在本机沙盒启动核对窗口与新图标；`package-store-distribution.py` 生成 `outputs/store-distribution/0.3.4-build20/TravelMediaManager-0.3.4-build20-MacAppStore.pkg`（SHA-256 `86694a3d40a5b254af7ece975511753267b50e18e1739f5284d67f36d96b046a`）。如需在终端按标准脚本重建，请设置 `TRAVEL_STORE_LOCAL_SIGNING_IDENTITY=9E6BAC02DAC17B20EE7C1D6526EC50C4CDD13B95` 运行 `scripts/build-store-app.sh` 后重新打包并核对摘要（脚本默认输出目录即 `outputs/app-store/旅行素材管家.app`）。
- 在最终商店签名包上完成真机验收：USB 扫描→缩略图→城市卡片与详情页勾选→导入落盘→中断／继续导入（断点续传）；补测 RAW／运动相机文件的日期元数据读取、离线城市匹配准确性与联网开关行为、按时间推断城市的实际效果、真实断连与日期极端边界。不把扫描取消或目录超时观察扩大为所有失败恢复均已验证。
- 更新后台：在 App Store Connect 将 build 20 上传并选为新构建，替换两张 build 12 旧截图（本地已备 `outputs/store-distribution/0.3.4-build20/screenshots/` 下 5 张 2560×1600 截图，也可在真机导入时用系统截图替换为实拍），按本文件文案更新商店描述与 Review Notes。公开隐私政策链接若指向 `main` 分支的 `docs/PRIVACY.md`，`main` 当前仍停在 0.3.1 文档——提交前需将本分支文档合并到 `main`（或把后台隐私政策网址改为已更新的分支／标签链接），并复核“未收集数据”标签（界面会调用系统缩略图服务与可选的系统地理编码，最近导入列表只存本机 UserDefaults，无开发者服务器、分析或广告）。
- 若需要 TestFlight 测试，另需准备该 Bundle ID 的 Mac App Store 分发描述文件并在打包时通过 `--profile` 嵌入（本次 `.pkg` 未嵌入描述文件，直接送审可忽略 TestFlight 警告邮件）。
- 审核联系人继续使用账号持有人已授权的资料，不写入公开仓库。首发范围不变（免费、排除欧盟 27 国的 148 个国家或地区草稿，以 App Store Connect 实际设置为准）。
- 保留本项目许可证与对应源码（GPL-3.0-or-later）；以实际分发二进制确定适用依赖范围；确认发布标签（建议 `v0.3.4-build20`）上的源码与提交包一致。
- 通过最终包验证后，用 Transporter、Xcode Organizer 或 altool 上传 build 20（本地已生成签名 `.pkg`，尚未配置自动上传凭证，脚本也不会执行上传），替换被拒版本的构建，更新 Review Notes 并重新提交。
