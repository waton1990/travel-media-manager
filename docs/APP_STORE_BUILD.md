# 商店沙盒候选构建

## 2026-11-17：原生 USB 候选 build13

当前构建配置为 **0.3.2 / build13，macOS 14.0 或更新版本**。USB 导入改用系统公开的 ImageCaptureCore 接口，直接编译进 Swift 主程序。构建脚本不再生成、复制或签名 Python USB helper，不打包 Python 运行库、PyInstaller 归档或旧 USB 依赖，也不再声明 SBPL 临时例外。自动判断“由我拍摄”不属于这个候选的功能。

本轮只更新构建配置、打包校验与离线测试；尚未生成、签名、上传或提交 build13 发行包。旧版本的本机验收、签名、上传与审核记录不能计作 build13 的验证结果。

37 项 `StorePackagingTests` 已通过，两个构建脚本的 Bash 语法检查、修改过的 Python 脚本语法检查及补丁空白检查均通过。这些离线检查不替代实际签名包或真机验收。

## 本地候选

```sh
TRAVEL_STORE_LOCAL_SIGNING_IDENTITY="你的 Developer ID 身份 SHA-1" bash scripts/build-store-app.sh
python3 scripts/verify-store-app.py "outputs/app-store/旅行素材管家.app"
python3 -m unittest discover -s Tests/StorePackagingTests -v
```

`build-store-app.sh` 使用显式指定的 Developer ID Application 身份生成本机沙盒候选，保留 hardened runtime 和安全时间戳。它不创建证书，也不执行 App Store 上传。输出位于 `outputs/app-store/`，只有验证成功才替换上一次候选；旧包另存到同目录的 `previous-build.*`。

`scripts/build-app.sh` 同样构建原生 Swift 应用，不再打包旧 USB helper。设置 `TRAVEL_SIGNING_IDENTITY` 时使用 Developer ID 签名；未设置时生成仅供本机开发的 ad-hoc 签名包。两种入口均使用当前公开沙盒权限并检查原生包结构；商店分发打包入口仍要求通过真实 Developer ID 候选验证。

## 包结构与权限

主应用保留 `io.github.waton1990.travel-media-manager` bundle ID。包内只有 `Contents/MacOS/TravelMediaManager` 一个 Mach-O。ImageCaptureCore 等系统框架由 macOS 提供，不复制进应用。资源包括图标、隐私清单、实际权限记录以及当前版本的 `LICENSE`、`NOTICE`、`THIRD_PARTY_NOTICES.md`；旧 `third-party/` Python 通知树不再整体复制进应用。

主程序声明以下公开权限，全部为 `true`：

- `com.apple.security.app-sandbox`：App Sandbox。
- `com.apple.security.files.user-selected.read-write`：访问用户通过系统选择器选择的素材和归档目录。
- `com.apple.security.network.client`：现有 Apple 地理编码查询。
- `com.apple.security.device.usb`：沙盒内使用公开 USB 设备接口。
- `com.apple.security.personal-information.photos-library`：ImageCaptureCore 照片导入所需的 hardened runtime 资源权限。

Apple 的 [ImageCaptureCore 文档](https://developer.apple.com/documentation/imagecapturecore) 要求 macOS 照片导入启用 hardened runtime 和 Photos Library entitlement，并明确 macOS 14+ 沙盒 USB 访问使用 `com.apple.security.device.usb`。应用保留已有的 `NSCameraUsageDescription` 用途说明。该权限配置不赋予应用新的删除或拍摄功能；实际操作范围以产品实现为准。

默认权限文件为 `packaging/store-app.entitlements`。`TRAVEL_STORE_APP_ENTITLEMENTS` 可指定替代文件，但校验仍只允许上述权限；替代文件不能重新加入 `temporary-exception.*`、沙盒继承、调试或关闭库验证等权限。正式分发 profile 只额外引入经校验的应用标识及团队标识。

`PrivacyInfo.xcprivacy` 继续声明实际使用的文件时间、磁盘空间和系统启动时间 API 原因及无追踪行为。存在该文件本身不代表隐私审核通过。

## 校验与验收范围

本地候选与商店提交副本共用原生包结构检查：核对 bundle ID、固定主程序、macOS 14+、用途说明、必要资源和权限记录，只允许主程序一个 Mach-O。资源采用明确清单，旧 helper 目录、Python 框架、脚本、运行时归档、改名后新增的载荷及符号链接均会被拒绝。未来需要增加资源时须同步审查此清单。

签名校验仍检查所有实际 Mach-O 的身份、严格签名、hardened runtime、安全时间戳和精确权限。提交包进一步要求指定团队和确切提交证书。打包测试覆盖纯原生布局、权限遗漏与例外、旧载荷、伪装成资源的额外代码、最低系统版本、签名身份、profile 和安装包证书边界。

build13 还需要从图形界面完成真机验收：通过系统选择器访问源和目标目录，发现 USB 设备，按日期扫描、预览和导入，检查取消与断连、照片及视频完整性、实况配对，以及手机原件保持不变。应在 macOS 14+ 的实际沙盒环境中验证，不能将旧 helper 的真机结果代入。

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
  --output "outputs/store-distribution/0.3.2-build13" \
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
