# 商店沙盒候选构建

## 2026-12-30：全新界面与新图标 build 20（当前候选）

当前构建配置为 **0.3.4 / build20，macOS 14.0 或更新版本**。在 build 19 的功能基础上，build 20 落地新版视觉设计并更换应用图标，核心归档、公开 USB 通道、断点续传与权限边界不变：

- **三栏布局**：左侧 208pt 步骤栏（1 旅行信息／2 选择素材／3 导入与校验）与“本次旅行”摘要、底部“来源提示”图例或“最近导入”；中间工作区（浅灰画布 #F4F5F7 自适应暗色＋纯白卡片）；右侧 296pt 固定“导入预览／快速查看”检查器，底部固定主操作按钮与安全提示。默认窗口尺寸改为 **1240×800**（最小 1080×700），顶部工具栏 `.principal` 位置放 iPhone／文件夹分段切换或本次旅行摘要按钮。
- **旅行信息表单**：标签左置的白卡分组行（旅行名称、日期范围、拍摄时区、素材来源、保存到），来源与保存位置改为整块可点卡片；联网补查改为白卡右侧开关样式（仍默认关闭、仅向 Apple 地理编码发送未命中坐标）。文件夹预统计、LRF 忽略说明与多存储卷改选提示完整保留。
- **城市卡片与独立详情页**：城市改为封面缩略图卡片网格（勾选框只选本机拍摄、推断角标、三色来源计数、蓝色选择进度条、3 张小缩略图与“全选本城”）；点击封面／城市名进入城市详情页（左侧城市切换列、只选本机拍摄／全选本城（含排除）／全不选、按拍摄时间排序开关、缩略图网格与底部“已排除”折叠区）。点放大镜在右侧「快速查看」面板展示大图与判断依据，替代原 `.popover` 大图。
- **进度与结果模态面板**：扫描和复制／校验期间在主窗口上覆盖居中模态卡（圆环百分比、两阶段指示、已复制 X/Y GB、速度、预计剩余、当前文件与取消任务），主窗口不可误操作；完成、失败或取消（从归档转入）弹出结果面板，完成态显示文件总数与大小、目标文件夹卡、照片／视频／实况照片组数／用时及“在 Finder 中打开／完成”。`AppModel` 新增本地 `recentImports`（UserDefaults 键 `recentImports.v1`，最多 6 条文件夹名与路径）和 `resetForNewSettings()`。
- **新图标与资源**：`packaging/AppIcon.icns` 与 `assets/icon.png` 更换为墨绿「文件夹＋照片卡＋橙色导入箭头」图标（icns 经 `iconutil` round-trip 校验），`assets/app-preview.png` 更新为新版界面图。包内资源清单与 build 15～19 完全一致（不新增资源文件、不新增权限、无第三方库）；`Tests/StorePackagingTests/test_verify_store_app.py` 的构建号断言同步改为 20。`AppModel.swift` 内含仅在 `#if DEBUG` 生效的预览种子方法，release 编译不包含。

**2026-12-30 本地离线检查与测试通过 318 项**：核心 162 项（`swift test --disable-sandbox --disable-xctest --enable-swift-testing`，脚本内默认调用因工作环境沙盒嵌套 `sandbox-exec` 受限，改用 `--disable-sandbox` 通过）、AppModel 90 项、地点解析 29 项、商店打包 37 项；`python3 scripts/check-public-release.py` 通过（89 个公开文件，含新 `AppIcon.icns` 与 `icon.png`、`app-preview.png` 大小检查）。release 编译通过。

**2026-12-30 签名、打包与运行验证**：按 `build-store-app.sh` 相同步骤组装 `.app` 并以 Developer ID Application（`9E6BAC02…3B95`）＋ hardened runtime＋安全时间戳＋`store-app.entitlements` 签名，`scripts/verify-store-app.py` 通过（本地沙盒候选与 1 个 Mach-O）；实际 `open` 启动后通过 `lsappinfo` 核对 `sandboxed`、版本 `20`、bundle ID 正确、前台窗口正常渲染，Dock 新图标显示正常（完整 iPhone 导入落盘未在本轮真机执行）。随后用 `package-store-distribution.py` 与 3rd Party Mac Developer Application／Installer 证书生成商店分发包：`outputs/store-distribution/0.3.4-build20/TravelMediaManager-0.3.4-build20-MacAppStore.pkg`（4,928,677 字节，SHA-256 `86694a3d40a5b254af7ece975511753267b50e18e1739f5284d67f36d96b046a`，`profileEmbedded: false`，`uploaded: false`）。本机未配置该 App 的 Mac App Store 分发描述文件：直接提交 App Store 审核通常不需要嵌入描述文件，但若要开启 TestFlight 仍需另行准备 profile（参见 build 12 的 ITMS-90889 记录）。商店截图候选已导出到 `outputs/store-distribution/0.3.4-build20/screenshots/`（5 张 2560×1600，由真实 SwiftUI 视图用虚构演示数据渲染），尚未上传 App Store Connect。

**真机验收边界**：build 20 已验证本机沙盒启动、界面布局与配色、图标；build 13 的小样本实况／静态导出、build 16／18 的扫描与城市勾选记录见旧节。build 14～20 的完整导入落盘、断点续传真机恢复、RAW 元数据、离线城市匹配准确性与按时间推断效果仍须在最终提交包上补测。

## 2026-12-27：多卷提示与导入提速 build19（历史候选）

当前构建配置为 **0.3.4 / build19，macOS 14.0 或更新版本**。在 build16～18 的基础上（扫描范围与会话稳定性、城市直选与同名消歧、无定位时间推断、公开缩略图网格与非标准关联处理），build19 新增：文件夹来源选择后立刻预统计媒体文件数／总大小／被忽略 LRF 数量与空间（纯目录 stat）、`/Volumes` 下其他带 `DCIM`/`DJI` 的相机存储卷提示与一键改选、选择目录默认打开上次来源的上一级目录、复制进度显示已复制 X/Y GB／实时 MB/s／预计剩余时间；断点记录落盘间隔由 8 MB 提高到 256 MB（取消／出错时仍精确保存当前偏移），SHA-256 改用零拷贝视图。界面补充解释 LRF 为 DJI 低清代理视频（非 LUT）并显示忽略数量。这些改动不新增沙盒权限、不恢复旧 USB helper 或内部照片数据库访问、不新增第三方组件；包资源清单与 build15 相同（新增资源仅 `offline-cities.txt`，build15 已列入）。

**2026-12-27 本地离线检查通过 318 项**：核心 162 项、AppModel 90 项、地点解析 29 项、商店打包 37 项；`python3 scripts/check-public-release.py --tracked` 通过（89 个公开源码文件）。release 编译通过。

**2026-12-27 签名与打包验证**：工作环境不允许在沙盒内嵌套 `sandbox-exec`，`scripts/build-store-app.sh` 无法直接运行；按脚本相同步骤用 `swift build --disable-sandbox --configuration release --product TravelMediaManager` 编译、复制相同资源、以本机 Developer ID Application 身份签名（hardened runtime、安全时间戳、`packaging/store-app.entitlements`），`scripts/verify-store-app.py` 校验通过（本地沙盒候选与 1 个 Mach-O 的签名／权限）。随后用本机 3rd Party Mac Developer Application／Installer 证书与团队 ID 运行 `scripts/package-store-distribution.py`，生成 `0.3.4 / build19` 的 `.pkg` 并通过本地校验（位于临时目录，未写入 `outputs/`，未上传）。这只证明本地结构与签名检查通过，不代表商店审核或沙盒运行时行为已验收。

**真机验收状态**：build16／18 的扫描范围、来源判定、城市分组、缩略图显示与城市勾选已在真机核对（选定 3 天范围约 3 秒返回 27 项素材／43 个文件；选定 7 天范围约 1.6 秒返回 469 项，全选后无阻止问题、`prepare` 通过；GUI 中大坂 75/87 勾选正确、缩略图网格渲染正常、导入按钮可用，但未在该轮点击导入落盘）。build14～19 的完整导入落盘、真实断连／复制中断／断点续传、RAW 元数据读取、离线城市匹配准确性与真实 GPS 城市解析仍未完成真机验证；最终商店签名包未在真机启动运行，尚未上传或提交审核。

下方 build15／14／13 记录为对应版本的历史结果；build16～19 的新行为与打包结论须单独验收，不能沿用旧结论。

## 2026-12-21：断点续传、格式扩展与离线城市库 build15（历史）

当前构建配置为 **0.3.4 / build15，macOS 14.0 或更新版本**。在 build14 的公开 USB 通道与来源参考筛选基础上，build15 新增：文件夹与 iPhone 归档的断点续传（旅行目录内隐藏断点记录与分片，重扫后同选择可继续，可放弃断点）、常见相机 RAW／运动相机视频扩展名、随应用资源打包的全球离线城市库（GeoNames cities500，237,873 个地点，覆盖 246 个国家／地区，约 8.7 MB；默认本机匹配不联网，iPhone 来源可选联网补查）。

这些改动不新增沙盒权限、不恢复旧 USB helper 或内部照片数据库访问、不打包第三方可执行库。离线城市文本数据（约 8.7 MB）随应用资源打包，校验清单已加入 `Contents/Resources/offline-cities.txt`；`com.apple.security.network.client` 仅用于用户手动开启的联网补查。

2026-12-21 本地离线检查通过 300 项：152 项核心测试（新增断点续传、格式清单、离线城市索引等 13 项）、82 项 AppModel 检查、29 项地点解析（新增 4 项离线优先与联网开关检查）、37 项商店打包检查；`check-public-release.py --tracked` 通过。build15 尚未重建签名的商店候选包或提交包，尚未完成断点续传、RAW 元数据、离线城市匹配的真机验证，尚未上传或提交审核。

下方 build14／build13 记录为对应版本的历史结果；build15 的新行为与打包结论须单独验收，不能沿用。

## 2026-12-21：公开元数据来源筛选 build14（历史）

build14 的构建配置为 **0.3.3 / build14，macOS 14.0 或更新版本**。build14 在 build13 的 ImageCaptureCore 公开通道上，新增仅依据公开拍摄元数据的“本机拍摄／待确认／已排除”来源参考筛选：读取系统已返回的 EXIF／QuickTime 相机厂牌、型号、镜头与曝光参数，在所选日期范围内以占多数的相机型号作为本机基准；相机型号不同、或照片缺少相机拍摄信息（通常为保存、下载或截屏）的素材默认列入“已排除”折叠区；信息不足或视频缺少相机信息时列入“待确认”。判定仅为可撤销建议，不阻止手动勾选。

该功能不读取手机内部数据库，不新增沙盒权限、描述文件项、网络请求或第三方组件，仍使用原有权限清单与离线测试框架。城市和“位置未知”分组显示各档数量，并提供“选择本机拍摄”一键勾选；已排除素材展开后仍可逐个核对勾选。

2026-12-21 本地离线检查通过 283 项：139 项核心测试（新增 4 项来源判定用例）、82 项 AppModel 检查（新增 5 项一键选择用例）、25 项地点解析、37 项商店打包检查；`check-public-release.py --tracked` 通过。build14 尚未重建签名的商店候选包，尚未做真机验证，尚未上传或提交审核。

下方“2026-11-17：原生 USB 候选 build13”及其验收记录为 build13 的历史结果；build14 的界面、来源判定与打包结论须单独验收，不能直接沿用。

## 2026-11-17：原生 USB 候选 build13

当前构建配置为 **0.3.2 / build13，macOS 14.0 或更新版本**。USB 导入改用系统公开的 ImageCaptureCore 接口，直接编译进 Swift 主程序。构建脚本不生成、复制或签名 Python USB helper，不打包 Python 运行库、PyInstaller 归档或旧 USB 依赖，也不声明 SBPL 临时例外。该候选不包含自动“由我拍摄”分类（build14 增补的公开元数据来源参考筛选见上节，同样不读取内部索引）。

本地沙盒候选已构建，并通过 Developer ID 签名与原生包结构检查；2026-11-17 完成下述新通道的小样本真机验收。独立商店提交包仍在准备，最终包审计未完成，尚未上传或重新提交 build13。旧版本的签名、上传与审核记录不计作新包验证结果。

本轮累计留存 274 项通过的离线检查：135 Core、77 AppModel、25 Place、37 Packaging。135 项 Core 对应会话恢复修复；其余项目是此前相关版本的通过记录。后续时区缓存和进度刷新修复通过编译、当前候选签名及包结构检查，**没有宣称全部 274 项在最新修改后重跑**。构建脚本语法与补丁空白检查亦通过；离线结果不替代未覆盖的真机场景。

## 本地候选

```sh
TRAVEL_STORE_LOCAL_SIGNING_IDENTITY="你的 Developer ID 身份 SHA-1" bash scripts/build-store-app.sh
python3 scripts/verify-store-app.py "outputs/app-store/旅行素材管家.app"
python3 -m unittest discover -s Tests/StorePackagingTests -v
```

`build-store-app.sh` 使用显式指定的 Developer ID Application 身份生成本机沙盒候选，保留 hardened runtime 和安全时间戳。它不创建证书，也不执行 App Store 上传。输出位于 `outputs/app-store/`，只有验证成功才替换上一次候选；旧包另存到同目录的 `previous-build.*`。

`scripts/build-app.sh` 同样构建原生 Swift 应用，不打包旧 USB helper。设置 `TRAVEL_SIGNING_IDENTITY` 时使用 Developer ID 签名；未设置时生成仅供本机开发的 ad-hoc 签名包。两种入口均使用当前公开沙盒权限并检查原生包结构；商店分发打包入口仍要求通过真实 Developer ID 候选验证。

## 包结构与权限

主应用保留 `io.github.waton1990.travel-media-manager` bundle ID。包内只有 `Contents/MacOS/TravelMediaManager` 一个 Mach-O。ImageCaptureCore 等系统框架由 macOS 提供，不复制进应用。资源包括图标、隐私清单、实际权限记录、当前离线城市数据文件 `offline-cities.txt`，以及当前版本的 `LICENSE`、`NOTICE`、`THIRD_PARTY_NOTICES.md`；不复制任何旧 Python 通知树。

主程序声明以下公开权限，全部为 `true`：

- `com.apple.security.app-sandbox`：App Sandbox。
- `com.apple.security.files.user-selected.read-write`：访问用户通过系统选择器选择的素材和归档目录。
- `com.apple.security.network.client`：可选的 Apple 地理编码补查（默认关闭，仅在用户开启且离线城市库未命中时使用）。
- `com.apple.security.device.usb`：沙盒内使用公开 USB 设备接口。
- `com.apple.security.personal-information.photos-library`：ImageCaptureCore 照片导入所需的 hardened runtime 资源权限。

Apple 的 [ImageCaptureCore 文档](https://developer.apple.com/documentation/imagecapturecore) 要求 macOS 照片导入启用 hardened runtime 和 Photos Library entitlement，并明确 macOS 14+ 沙盒 USB 访问使用 `com.apple.security.device.usb`。应用保留已有的 `NSCameraUsageDescription` 用途说明。该权限配置不赋予应用新的删除或拍摄功能；实际操作范围以产品实现为准。

默认权限文件为 `packaging/store-app.entitlements`。`TRAVEL_STORE_APP_ENTITLEMENTS` 可指定替代文件，但校验仍只允许上述权限；替代文件不能重新加入 `temporary-exception.*`、沙盒继承、调试或关闭库验证等权限。正式分发 profile 只额外引入经校验的应用标识及团队标识。

`PrivacyInfo.xcprivacy` 继续声明实际使用的文件时间、磁盘空间和系统启动时间 API 原因及无追踪行为。存在该文件本身不代表隐私审核通过。

## 校验与验收范围

本地候选与商店提交副本共用原生包结构检查：核对 bundle ID、固定主程序、macOS 14+、用途说明、必要资源和权限记录，只允许主程序一个 Mach-O。资源采用明确清单，旧 helper 目录、Python 框架、脚本、运行时归档、改名后新增的载荷及符号链接均会被拒绝。未来需要增加资源时须同步审查此清单。

签名校验仍检查所有实际 Mach-O 的身份、严格签名、hardened runtime、安全时间戳和精确权限。提交包进一步要求指定团队和确切提交证书。打包测试覆盖纯原生布局、权限遗漏与例外、旧载荷、伪装成资源的额外代码、最低系统版本、签名身份、profile 和安装包证书边界。

### 2026-11-17 新通道小样本真机结果

环境为 macOS 27.2.1 与 iPhone 18 Pro Max／iOS 27.0.1，使用当前公开 USB 通道的本地沙盒候选。没有将旧 helper 的成功记录当作此次导入成功。

| 检查 | 实际结果 |
| --- | --- |
| 设备访问与扫描 | 在正常系统认证后取得原格式目录，完成日期筛选；时区缓存和进度刷新修复后的扫描界面保持响应。 |
| 素材确认 | “位置未知”列表显示日期与类型，可逐项选择一张实况照片和一段独立视频；未声称本次验证了 GPS 到真实城市名称的解析。 |
| 完整实况模式 | 两项素材导出 3 个文件，界面显示复制与校验完成；新输出与既有本地基线直接逐字节、SHA-256 比较一致。Apple `PHLivePhoto` 返回非降级的完整结果，配套视频通过 AVFoundation 可播放性检查。 |
| 仅静态模式 | 相同两项选择导出 2 个文件，恰好保留静态照片与独立视频，结果目录无实况配套视频；两文件与基线逐字节及 SHA-256 一致。仅凭结果目录不能证明从未请求配套视频字节，设备读取轨迹另行核对。 |
| 独立视频 | 完整模式下通过 AVFoundation 可播放性和视频轨道检查；仅静态模式保留相同字节。没有做逐帧解码或完整人工播放。 |
| 取消与超时 | 本轮真机排查已观察扫描取消和目录有界等待超时，相应逻辑有离线覆盖；不等同于完成所有复制中断场景。 |

这是一套设备上的少量文件验收，不涵盖整个图库、全部编码或所有系统。对照基线是历史本地导出文件，没有重新读取手机内部数据库来证明所有内部资源一致。实际断连、目录变化、复制中断、iCloud-only 资源、真实 GPS 城市解析和日期极端边界仍需补测。最终商店重签包还应独立核对结构、权限和签名，不能把本地候选的检查直接算作提交包审计。

## 生成独立商店提交包

`package-store-distribution.py` 从已经通过本地验证的候选生成独立副本，拒绝覆盖现有输出，不修改原包或执行上传。先检查本地输入和证书清单：

```sh
python3 scripts/package-store-distribution.py \
  "outputs/app-store/旅行素材管家.app" --check-only
```

准备好应用与安装包分发证书后，显式提供 SHA-1 指纹和团队 ID：

```sh
python3 scripts/package-store-distribution.py \
  "outputs/app-store/旅行素材管家.app" \
  --output "outputs/store-distribution/0.3.4-build20" \
  --app-identity "应用分发证书 SHA-1" \
  --installer-identity "安装包分发证书 SHA-1" \
  --team-id "团队 ID"
```

需要描述文件时增加 `--profile /绝对路径/Store.provisionprofile`。脚本只接受本应用显式商店分发 profile，并核对团队、有效期、签名证书和非开发配置。TestFlight 需要嵌入相应 profile；最终描述文件要求应按实际分发目标确认。

脚本在副本中重新验证原生结构，使用商店提交证书签名主包，再由 `productbuild` 生成安装到 `/Applications` 的 `.pkg`，核对安装包提交证书、指纹和可信状态，并保存构建信息及 SHA-256。应用提交证书要求 Apple WWDR CPS 的 **Mac Application Submission OID `.7`**，安装包要求 **Mac Installer Package Submission OID `.8`**；`.9` 是 Apple 商店后续重签用途。

`pkgutil` 可能把开发者提交用的 Mac Installer 证书显示为 `signed by a developer certificate issued by Apple (Development)`。校验器接受这一精确状态，同时检查证书名称与指纹；不会接受不受信任或过期状态。

## 历史记录

2026-10-28 的 0.3.2 / build12 使用旧 Python USB helper 和 SBPL 例外。该包曾通过 50 个 Mach-O 的本地审计，并已上传；当日 15:24（UTC+08:00）正式提交后观察到 Waiting for Review。同日上传后的 Apple 邮件中的 ITMS-90889 指向缺失 profile 导致的 TestFlight 不可用。以上均为 build12 的历史事实，不说明 build13 已通过任何构建、真机或商店审核。

2026-10-27 的 USB 真机导入验收对应 build11；build12 的 332 项离线检查也包含旧 USB 实现。旧源码和验收记录保留供追溯，不作为当前原生实现的验收结论。

参考：[ImageCaptureCore](https://developer.apple.com/documentation/imagecapturecore)、[Photos Library 权限](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.personal-information.photos-library)、[Apple WWDR CPS v3.0](https://images.apple.com/certificateauthority/pdf/Apple_WWDR_CPS_v3.0.pdf)、[正式签名](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac/)、[安装包签名](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)、[描述文件要求](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles)。
