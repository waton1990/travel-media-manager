# 维护与发布

## 当前状态

当前版本为 **0.3.4 build 20**、最低 macOS 14，iPhone 导入使用 Apple 公开的 ImageCaptureCore 接口，并按公开 EXIF／QuickTime 元数据在本机给出“本机拍摄／待确认／已排除”的来源参考判定（不读取内部数据库、不新增权限）；支持断点续传、常见相机 RAW／运动相机视频扩展名与内置离线城市库（联网补查默认关闭、可按需开启），以及按日期预筛的扫描、城市卡片直选与同名自动序号消歧、无定位素材按拍摄时间推断城市、缩略图网格与大图预览、多存储卷来源提示和复制进度／速度显示。主应用仅依赖 Swift 与 Apple 系统框架，并随资源打包 GeoNames／CLDR 离线城市文本数据（见 [依赖说明](DEPENDENCIES.md)）。商店签名、权限与包验证以 [APP_STORE_BUILD.md](APP_STORE_BUILD.md) 为准，待提交文案见 [APP_STORE_LISTING.md](APP_STORE_LISTING.md)。

发布前运行核心、AppModel、地点解析与打包的离线检查，检查公开源码范围，再构建并审计最终签名包。离线测试不能替代真机验收：至少验证日期边界、GPS／未知位置、逐项选择、原格式文件、完整实况／仅静态、独立视频，以及断连、目录变化与取消。未完成的项目必须明确记录，不得沿用旧版本的真机结论。

## 1. 开发、版本与验证

按 [贡献说明](../CONTRIBUTING.md) 在功能分支开发；较大行为变更先通过 Issue 对齐需求。

- 修改 `packaging/Info.plist` 的 `CFBundleShortVersionString` 和递增的 `CFBundleVersion`，保留应用标识。
- 更新 `CHANGELOG.md`、受影响的使用及隐私说明；README、安装说明与发布说明中的版本、附件名称、兼容范围应一致。

```sh
bash scripts/test.sh
bash scripts/test-app-model.sh
bash scripts/test-place-resolution.sh
python3 -m unittest discover -s Tests/StorePackagingTests -v
python3 scripts/check-public-release.py --tracked
```

提交前检查暂存内容。不要提交媒体、设备索引、配对记录、私人日志、`work/` 或 `outputs/`。合并到 `main` 后确认 GitHub Actions 通过；CI 只做合成检查，不构建发行包，也不代替真机验收。

## 2. 构建、签名与公证

```sh
bash scripts/build-app.sh
codesign --verify --deep --strict "outputs/旅行素材管家.app"
```

应用位于 `outputs/旅行素材管家.app`。构建脚本编译 Swift 主程序并复制图标、隐私清单与许可文件，不构建任何 Python 组件。

### Developer ID 签名与 Apple 公证

不指定 `TRAVEL_SIGNING_IDENTITY` 时，脚本生成 ad-hoc 签名的本地开发包。对外发布的签名包使用登录钥匙串中的 **Developer ID Application** 身份；私钥、证书和公证凭据都不放入仓库或发行附件。全部签名与结构校验通过后才会替换输出，旧应用留在 `outputs/` 的备份目录。

```sh
security find-identity -v -p codesigning
TRAVEL_SIGNING_IDENTITY="你的 Developer ID 身份 SHA-1" bash scripts/build-app.sh
```

首次公证前，由发布者在 Apple 账户网站创建 App 专用密码，并通过 `notarytool store-credentials` 交互保存到本机钥匙串；密码不写入命令、源码、日志或聊天。以下邮箱、Team ID 替换为实际值：

```sh
xcrun notarytool store-credentials travel-media-manager-notary \
  --apple-id "开发者 Apple 账户邮箱" --team-id "开发者 Team ID" \
  --keychain "$HOME/Library/Keychains/login.keychain-db"
mkdir -p work/notarization
ditto -c -k --sequesterRsrc --keepParent "outputs/旅行素材管家.app" \
  work/notarization/submission.zip
xcrun notarytool submit work/notarization/submission.zip \
  --keychain-profile travel-media-manager-notary \
  --keychain "$HOME/Library/Keychains/login.keychain-db" --no-wait
```

确认 `Successfully uploaded file` 后等待结果，用 `notarytool info` / `notarytool log` 查看状态并保存记录。**只有状态为 Accepted 才能标记公证通过。** 检查日志后装订票据：

```sh
xcrun stapler staple "outputs/旅行素材管家.app"
xcrun stapler validate "outputs/旅行素材管家.app"
codesign --verify --deep --strict "outputs/旅行素材管家.app"
python3 scripts/verify-app-signature.py "outputs/旅行素材管家.app" --developer-id
```

装订会修改应用包，此后须重新生成最终 ZIP 与摘要。官方参考：[公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)。

### App Store 提交包

从已通过本地验证的沙盒候选生成：

```sh
python3 scripts/verify-store-app.py "outputs/app-store/旅行素材管家.app"
python3 scripts/package-store-distribution.py \
  "outputs/app-store/旅行素材管家.app" \
  --output "outputs/store-distribution/<版本>-build<构建>" \
  --app-identity "<应用分发证书 SHA-1>" \
  --installer-identity "<安装包分发证书 SHA-1>" \
  --team-id "<团队 ID>"
```

证书、描述文件与准入要求见 [APP_STORE_BUILD.md](APP_STORE_BUILD.md)。脚本输出带 `BUILD_INFO.json`、签名说明与 `.pkg`，用 `pkgutil --check-signature` 与 `shasum -a 256` 复核。

## 3. 冻结新标签与附件

确认工作区干净、构建对应当前提交且 CI 已通过，再创建新标签。**旧标签和已发布附件不重写；修正已发布版本时使用新版本与新标签。** 以下以目标版本 / 构建号为例：

```sh
release_version=0.3.4
release_build=19
release_tag="v${release_version}"
git tag -a "$release_tag" -m "$release_tag"
git push origin "$release_tag"
mkdir -p work/release
git archive --format=tar.gz --prefix="travel-media-manager-${release_version}/" \
  --output="work/release/travel-media-manager-${release_version}-source.tar.gz" "$release_tag"
ditto -c -k --sequesterRsrc --keepParent "outputs/旅行素材管家.app" \
  "work/release/TravelMediaManager-${release_version}-build${release_build}-arm64.zip"
```

在 `work/release/` 写入 `BUILD_INFO.json`（版本、build、`git rev-parse "$release_tag^{commit}"` 的完整提交、工具链与架构、签名/公证状态、测试范围、附件名称与 SHA-256）及 `release-notes.md`。当前附件共 4 项：应用 ZIP、本项目源码归档、`BUILD_INFO.json`、`SHA256SUMS.txt`。

```sh
(
  cd work/release
  shasum -a 256 *.zip *.tar.gz BUILD_INFO.json > SHA256SUMS.txt
  shasum -a 256 -c SHA256SUMS.txt
)
```

## 4. 草稿、下载复核与公开

```sh
gh release create "$release_tag" --verify-tag --draft --prerelease \
  --title "$release_tag · build $release_build" \
  --notes-file work/release/release-notes.md
gh release upload "$release_tag" work/release/*.zip work/release/*.tar.gz \
  work/release/BUILD_INFO.json work/release/SHA256SUMS.txt
gh release download "$release_tag" --dir work/release-download
(
  cd work/release-download
  shasum -a 256 -c SHA256SUMS.txt
)
```

下载目录应事先不存在。核对下载清单与本地一致、附件齐全；解压应用核对版本、架构与签名，检查源码与标签提交一致后，才取消草稿：

```sh
gh release edit "$release_tag" --draft=false --prerelease
```

公开后用未登录方式检查仓库、Release 与附件下载入口。CI 不会自动执行以上发布命令。

## 许可与后续贡献

自己发布和接收贡献均应遵循 [LICENSE](../LICENSE)、[NOTICE](../NOTICE)、[第三方说明](../THIRD_PARTY_NOTICES.md) 与 [贡献权利说明](../CONTRIBUTING.md#许可证与贡献权利)。项目采用 GPL-3.0-or-later；收费、升级或增加贡献者不应成为省略许可与源码材料的理由。本文是维护流程，不替代逐项阅读适用许可证。
