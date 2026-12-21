# Mac App Store 提交材料草稿

本文件对应 **0.3.4 / build 15** 的本地修改，不表示已上传、通过审核或公开上架。发送审核说明前须以最终包审计和真机验收结果核对下文。

## 2026-11-17 准备状态

| 项目 | 状态 |
| --- | --- |
| 上一份提交 | 0.3.2 build 12 于 2026-10-28 15:24 中国时间提交；2026-11-16 因 Guideline 2.4.5(i) 拒绝。Apple 不授予访问 `/private/var/run/usbmuxd` 的临时 SBPL 例外。 |
| build 13 迁移 | 移除旧 USB socket／内部照片数据库通道，改用 ImageCaptureCore 公开接口；最低 macOS 14。最终签名包仍需审计，不能沿用 build 12 包结论。 |
| build 14 增补 | 新增仅依据公开拍摄元数据（EXIF／QuickTime 的相机厂牌、型号、镜头与曝光参数）在本机推断的“本机拍摄／待确认／已排除”来源参考筛选；不读取内部数据库，不新增权限、描述文件项或网络请求。判定可逐项覆盖，不阻止手动选择。尚未完成真机验证、最终包审计或提交。 |
| build 15 增补 | 新增断点续传（旅行目录内隐藏断点记录与未完成分片，重扫同选择可继续或放弃断点）、常见相机 RAW／运动相机视频扩展名、内置全球离线城市库（GeoNames cities500 约 23.8 万个地点 + Unicode CLDR 国名，覆盖 246 个国家／地区；默认本机匹配不联网；iPhone 可选联网补查，默认关闭）。新增离线城市文本资源（约 8.7 MB），不新增沙盒权限、不打包第三方可执行库。尚未重建商店包、尚未真机验证或提交。 |
| 产品边界 | 来源分级是参考建议而非 Apple 官方“由我拍摄”分类：缺少相机拍摄信息的照片（通常为保存、下载或截屏）或拍摄设备与主力机型不同的素材默认放入“已排除”折叠区，仍可展开手动勾选；信息不足时列入“待确认”。用户在城市及未知位置中确认最终选择。城市优先用内置离线城市库按坐标本机匹配，离线未命中默认列为未知；iPhone 来源可手动开启联网补查（发送未命中坐标给 Apple）。 |
| 连接流程 | 从扫描到选择和归档保持同一公开会话；断连或目录变化要求重新扫描，取消可结束读取。 |
| 真机验收 | 已在一套设备上完成日期筛选、“位置未知”逐项选择及完整实况 3 文件／仅静态 2 文件的小样本导出。新文件与既有本地基线逐字节一致，完整实况通过 Apple API 加载；真实 GPS 城市解析、日期极端边界和断连等仍未覆盖。 |
| 已有后台资料 | build 12 时已保存“未收集数据”、4+、内容版权 No 和两张文件夹来源截图；构建 13／14 需按最终行为复核，未声称已更新后台。 |
| 许可与打包 | 新主应用仅使用 Apple 系统框架，不分发旧 Python USB 运行库；保留本项目 GPL 许可与通知。最终包仍须核对无旧运行库及第三方二进制残留。 |

现有两张商店截图来自文件夹来源流程，不是新 iPhone 选择界面截图；保留或更换前须核对当前真实界面。构建和验收记录见 [APP_STORE_BUILD.md](APP_STORE_BUILD.md)。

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

连接 iPhone 后，通过数据线扫描可读取的照片与视频。按日期筛选，再展开城市或地区，根据文件名、日期、类型与来源提示逐项选择；也可一键“选择本机拍摄”或全选。来源提示由公开拍摄元数据（相机型号、镜头与曝光参数等）在本机推断为“本机拍摄”“待确认”或“已排除”，用于减少同时间段保存、下载或截屏素材的干扰；它不是 Apple 官方分类，判定仅供参考，已排除项目仍可展开核对并手动勾选。

城市优先用内置全球离线城市库（GeoNames cities500，约 23.8 万个地点，覆盖 246 个国家／地区）按拍摄坐标本机匹配，不联网；离线未命中默认列为“位置未知”，可由你逐项加入。iPhone 来源可手动开启“离线城市库未匹配时联网查询”，仅此时将未命中坐标交给 Apple 地理编码。列表没有缩略图，无法确认的项目请先在手机上查看。

实况照片默认保存静态照片与配套短视频，也可以只保存静态照片；独立视频照常导入。应用保留提供的文件格式，不转码。仅支持可以可靠识别的资源组合，读取或关联异常会显示提示。

也支持从相机存储卡、外置磁盘和普通文件夹归档照片、视频和音频，包含常见相机 RAW（CR2、CR3、NEF、ARW、RAF、RW2、ORF、PEF、DNG、X3F 等）与运动相机／摄像机视频（MTS、M2TS、INSV、MXF、AVI、WebM 等），通过系统窗口选择来源与保存位置，无需手写路径。忽略 LRF／LRV／THM／AAE 等辅助文件，不覆盖、移动或删除源文件。

归档中断、失败或取消后，未完成内容以隐藏断点文件和分片保留；重新扫描并保持相同选择后可点击“继续归档”从断点恢复，也可“放弃断点”清理未完成分片。已校验完成的文件不会重复复制。

使用 iPhone 时请接线、解锁并信任 Mac，从扫描到导入结束保持连接。断线或素材列表变化后需重新扫描。大图库的日期检查可能较慢；系统未提供的文件不可导入，应用不主动从 iCloud 下载。

## 审核说明草稿

以下仅为准备发送的英文 Review Notes，记录已完成的小样本验收及其边界。**最终商店提交包仍待审计，尚未上传或重新提交；本地文档尚未更新到后台。**

Travel Media Manager is a macOS utility that copies user-selected travel media into a new user-selected folder. It does not modify or delete source media. There is no app account or login. This version requires macOS 14 or later.

This build addresses the Guideline 2.4.5(i) rejection of build 12. The temporary `com.apple.security.temporary-exception.sbpl` entitlement for `/private/var/run/usbmuxd` has been removed. The iPhone implementation has been replaced with Apple's public ImageCaptureCore APIs. The app no longer accesses that socket directly or reads the iPhone's internal Photos.sqlite/search databases. The old Python USB helper and its runtime are not included in this app.

For folder import, enter a trip name and inclusive date range, choose source and destination folders using the standard macOS open panel, scan, review the results, and start archiving. Supported photos, videos and audio require a usable capture date; common camera RAW and action-camera video extensions are included. Auxiliary/proxy files such as LRF, LRV, THM, AAE and XMP are ignored. Interrupted, failed or cancelled archives keep a hidden resume journal and `.travelarchive-*.partial*` files inside the travel folder; after re-scanning with the same selection, “Continue Archive” resumes from verified bytes without re-copying completed files, or “Discard Resume” removes unfinished temp files and the journal.

For iPhone import, connect an iPhone by USB, unlock it, trust the Mac, and allow the system's access prompts. If access is still reported as restricted after unlocking, open Photos on the iPhone, complete the normal system authentication if prompted, and retry scanning. This troubleshooting step does not require disabling Face ID or changing privacy protection settings. Select the iPhone source and find the device. Enter the trip name, dates, travel time zone and destination. Scan, then expand the city/region or Unknown Location groups to review origin hints, filenames, dates and types, and select items individually. City and Unknown Location groups offer “Select captured here”, Select All and Clear All. Nothing is selected by default. The list shows origin hints, filenames, dates and types, without thumbnails.

Origin hints are computed on device from public camera metadata already provided by ImageCaptureCore (EXIF/QuickTime make, model, lens and exposure tags). Assets matching the dominant camera model in the selected date range are marked captured here; photos without camera capture tags (typically saved, downloaded or screenshots) or assets from a clearly different camera model are placed in a collapsed “excluded” section; insufficient or conflicting evidence is marked “needs review”. These hints are advisory only, are not Apple's official “Taken by Me” classification, do not read any internal Photos database, are not uploaded, and never prevent manual selection; users can expand excluded items and tick any of them.

Keep the iPhone unlocked and connected throughout scanning, selection and import. The app retains the same public device session. Disconnection or a catalog change invalidates the plan and requires a new scan; cancellation closes access. Scanning checks available file metadata across the supported catalog, including dates outside the selected range, so large libraries may take longer.

Live Photos are selected as whole assets. Complete mode retains the still and companion video and verifies their pairing identifiers after copying; still-only mode omits the companion video. Independent videos remain eligible. The app requests original-format assets and does not transcode; this is not a claim that all system-exported files have been proven byte-identical to internal library originals. Unavailable files or associations that cannot be reliably established are reported instead of counted as successful imports.

The app runs in App Sandbox, uses public USB media access, and writes results only in the folder selected by the user. It does not install a privileged service. GPS coordinates are first matched locally against a bundled worldwide offline city index derived from GeoNames cities500 (about 238,000 places across 246 countries/territories; CC BY 4.0) and Unicode CLDR territory names; this lookup makes no network request. An off-by-default switch on the iPhone source, “Query network when the offline city index misses”, lets the user opt in to sending unmatched coordinates to Apple's CLGeocoder for city names; media content is never sent for geocoding. Missing coordinates, offline misses without the switch, or failed lookups remain under Unknown Location. The offline labels are approximate (nearest place within 150 km; populated places above roughly 500 residents or administrative seats are included; smaller villages are absent). No new sandbox entitlement or third-party executable library was added; only a text data resource is bundled. There are no developer-operated media servers, analytics, advertising or tracking SDKs.

Real-device checks on November 17, 2026 used a local sandboxed build on macOS 27.2.1 with an iPhone 18 Pro Max running iOS 27.0.1. Date filtering and individual selection under Unknown Location completed with a responsive UI. A selected Live Photo and a standalone video produced three files in complete mode, and two files in still-only mode. Both outputs matched the corresponding historical local original-format baseline by direct byte comparison and SHA-256. Apple's PHLivePhoto API loaded the new pair as a complete, non-degraded Live Photo, and AVFoundation reported the videos playable. The still-only output contained the still and standalone video, without a Live Photo companion video.

This is a small sample on one device setup, not a claim of compatibility with every resource or system. Byte identity is relative to the existing local baseline; no internal iPhone database was read for this verification. Video playability checks were not full-frame decoding or complete human playback. Scan cancellation and bounded catalog timeouts were observed during this migration's device checks and have offline coverage; physical disconnection, catalog changes during use, interrupted copying, actual GPS-to-city results and extreme date boundaries remain unverified on-device. The final store-distribution package still requires its own audit before upload.

## 重新提交前待完成

- 审计最终 build 15 签名包的权限、最低系统、应用版本及资源，确认临时 SBPL 例外和旧 USB／Python 运行库已移除，并确认仅新增离线城市文本资源、未新增权限。
- 保留 build 13 已完成的小样本结果，补测 build 14／15 的来源判定、断点续传（真实断连、复制中断、校验中断与放弃断点）、RAW／运动相机文件的日期元数据读取、离线城市匹配准确性与开关行为、日期极端边界和目录变化等未覆盖场景；不把扫描取消或目录超时观察扩大为所有失败恢复均已验证。
- 更新真实截图和当前产品文案，确认隐私政策公开页面与候选行为一致；现有“未收集数据”标签需复核 Apple 的定义，不能把无开发者服务器理解为无任何网络请求。
- 审核联系人继续使用账号持有人已授权的资料，不写入公开仓库。首发范围不变；若增加欧盟地区，再确认 DSA 身份与公开联系资料。
- 保留本项目许可证与对应源码；以实际分发二进制确定适用依赖范围。
- 通过最终包验证后上传 build 15，替换拒绝版本的构建、更新 Review Notes 并重新提交；本地文档编辑不会完成后台这些操作。
