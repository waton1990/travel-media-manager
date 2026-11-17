# 维护与发布

## 当前 build 13 发布路径

当前版本为 0.3.2 build 13、最低 macOS 14，iPhone 实现已转向公开 USB 媒体接口。主应用构建不再包含 Python USB helper；下方的旧版依赖打包／附件清单不能直接用于 build 13。商店签名、权限与包验证以 [APP_STORE_BUILD.md](APP_STORE_BUILD.md) 为准，待提交文案见 [APP_STORE_LISTING.md](APP_STORE_LISTING.md)。

发布前运行核心、AppModel、地点解析、公开媒体映射及打包的离线检查，检查公开源码范围，再构建并审计最终签名包。离线测试不能替代沙盒真机验收：至少验证日期边界、GPS／未知位置、逐项选择、原格式文件、完整实况／仅静态、独立视频，以及断连、目录变化与取消。未完成的项目必须明确记录，不能沿用 build 12 真机结论。

当前流程仅在本地准备；真机验收、最终包审核材料核对、上传与重新提交另行执行。应用不附带旧 Python 二进制和整个旧通知树，但保留本项目许可与第三方范围说明；仓库中的历史通知不删除。源码快照只是对应项目源码，不是第三方原生库完备性认证。

## 以下为 build 10–12 历史发布流程

保留用于追溯旧版签名、公证和源码交付。使用对应旧标签和实际依赖清单；其中 Python 固定版本、helper 自检、旧附件数量及示例版本不代表 build 13。当前商店包采用上面的独立流程。

后续开发在独立的公开仓库 [waton1990/travel-media-manager](https://github.com/waton1990/travel-media-manager) 中进行。以下命令从仓库根目录执行；发布时使用干净 checkout，避免沿用旧的应用目录、Python 环境或附件。需要 macOS、包含 Swift Testing 的 Xcode 或 Command Line Tools、uv，以及已获仓库发布权限的 GitHub CLI。

## 1. 开发、版本与验证

按 [贡献说明](../CONTRIBUTING.md) 在功能分支开发，例如 `codex/next-release`；较大行为变更先通过 Issue 对齐需求。

- 修改 `packaging/Info.plist` 的 `CFBundleShortVersionString` 和递增的 `CFBundleVersion`，保留应用标识。
- 更新 `CHANGELOG.md`、受影响的使用及隐私说明；README、安装说明与发布说明中的版本、附件名称、兼容范围应一致。
- 若更换依赖或构建运行库，先完成下文的通知与源码复核，再提交最终发布代码。

```sh
bash scripts/test.sh
python3 -m unittest discover -s Tests/USBHelperTests -v
bash scripts/test-app-model.sh
bash scripts/test-place-resolution.sh
python3 scripts/check-public-release.py
```

提交前检查暂存内容，再运行 `python3 scripts/check-public-release.py --tracked`。不要提交媒体、设备索引、配对记录、私人日志或 `work/`、`outputs/`。合并到 `main` 后，确认该提交的 GitHub Actions 通过。CI 只做合成检查，不构建发行包，也不代替真机验收；真机检查应单独记录实际设备、系统和范围。

## 2. 构建与依赖材料

```sh
bash scripts/build-app.sh
codesign --verify --deep --strict "outputs/旅行素材管家.app"
python3 scripts/prepare-source-bundle.py --output work/dependency-sources
```

应用位于 `outputs/旅行素材管家.app`。构建脚本包含 USB 组件构建，使用 `scripts/usb-helper-requirements.lock`，并收集组件通知到 `work/usb-helper/dist/iphone-usb-helper/ThirdParty`。它还会将项目 `LICENSE`、`NOTICE`、`THIRD_PARTY_NOTICES.md` 和 `third-party/` 复制进应用。

发布前依据 [依赖说明](DEPENDENCIES.md) 核对实际二进制、通知及源码：

- 核对生成的 Python 源码清单与锁文件，更新受影响的 `third-party/` 清单、许可证、原生运行库通知和打包分析记录。收集脚本不会自动证明新依赖已满足全部许可要求。
- `prepare-source-bundle.py` 仅生成 Python 源码合集及其 `.sha256`，**不生成 Rust 源码合集**。`cryptography-rust-sources.tar.gz` 必须对应实际 cryptography 版本的 sdist 中的 `Cargo.lock`，按其中校验值准备 crate 源码，同时核对 `third-party/cryptography-rust-source-manifest.json` 和相关通知。只有依赖及对应源码未变且摘要核对通过时，才复用旧合集；更新版本后重新准备。
- 记录实际 Python、Swift、macOS、依赖及架构信息；不要沿用上次的测试结论。通知或源码需要修正时，先提交修正并重新构建、验证，再定标签。

### Developer ID 签名与 Apple 公证

不指定 `TRAVEL_SIGNING_IDENTITY` 时，脚本仍生成 ad-hoc 签名的本地开发包。对外发布的签名包使用登录钥匙串中的 **Developer ID Application** 身份；私钥、CSR、证书和公证凭据都不放入仓库或发行附件。构建会固定 CPython 3.12.14，并校验主程序及每个内嵌 Mach-O 的签名；全部完成后才替换输出，旧应用留在 `outputs/` 的备份目录。

```sh
security find-identity -v -p codesigning
TRAVEL_SIGNING_IDENTITY="你的 Developer ID 身份 SHA-1" bash scripts/build-app.sh
```

身份可用不等于已经完成公证。首次公证前，在 Apple 账户网站本人创建 App 专用密码，然后通过 `notarytool store-credentials` 的交互提示保存到本机钥匙串。密码不写入命令、源码、日志或聊天；不要使用 `--sync`。以下命令中的邮箱、Team ID 和钥匙串路径由发布者替换：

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

先确认工具报告 `Successfully uploaded file` 并正常退出，再等待公证结果。`history` / `info` 中出现 `In Progress` 可能只是已创建提交记录，不能单独证明上传完成。默认输出可显示上传进度；`--output-format json` 会抑制进度，直到上传操作结束才输出，静默本身不等于失败。上传链路确有问题时，可尝试 Apple 提供的 `--no-s3-acceleration`。保存返回的提交 ID，用 `notarytool info` 检查状态并通过 `notarytool log` 保存结果。**只有状态为 Accepted 才能标记公证通过。** 检查日志后，把票据装订到应用：

```sh
xcrun stapler staple "outputs/旅行素材管家.app"
xcrun stapler validate "outputs/旅行素材管家.app"
codesign --verify --deep --strict "outputs/旅行素材管家.app"
python3 scripts/verify-app-signature.py "outputs/旅行素材管家.app" --developer-id
spctl --assess --type execute --verbose=2 "outputs/旅行素材管家.app"
```

票据装订会修改应用包，所以必须在此之后重新生成最终 ZIP 与摘要；不能把待公证提交 ZIP 当成最终发行包，也不能向 ZIP 装订票据。验证签名后的 USB 离线 `selfcheck`、应用启动，以及浏览器实际下载后的首次打开；真机验收范围另行记录。安装与发布说明只声明实际完成的检查，不要求用户关闭系统安全保护。官方参考：[公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)、[Developer ID 证书](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/)。

## 3. 冻结新标签与附件

以下以 `0.3.1` / build `10` 为例，执行时使用目标版本，并与最终 `Info.plist` 一致。确认工作区干净、构建对应当前提交且该提交 CI 已通过，再创建新标签。**旧版本标签和已发布附件不重写；修正已发布版本时使用新版本及新标签。**

```sh
release_version=0.3.1
release_build=10
release_tag="v${release_version}"
git status --short
git tag -a "$release_tag" -m "$release_tag community preview"
git push origin "$release_tag"
mkdir -p work/release
git archive --format=tar.gz --prefix="travel-media-manager-${release_version}/" \
  --output="work/release/travel-media-manager-${release_version}-source.tar.gz" "$release_tag"
ditto -c -k --sequesterRsrc --keepParent "outputs/旅行素材管家.app" \
  "work/release/TravelMediaManager-${release_version}-build${release_build}-arm64.zip"
cp work/dependency-sources/python-dependency-sources.tar.gz* work/release/
```

上例适用于在 Apple Silicon 上验证的 arm64 包；文件名不能代替架构验证。`work/release/` 应为本次新建的附件目录，不混入旧包。

再将已核对的 `cryptography-rust-sources.tar.gz` 及其 `.sha256` 放入该目录。创建 `BUILD_INFO.json`，记录版本、build、`git rev-parse "$release_tag^{commit}"` 得到的完整提交、实际工具链与架构、签名状态、公证提交 ID 和 Accepted 状态、票据验证与 Gatekeeper 评估结果、测试范围，以及应用和源码附件的名称、大小与 SHA-256。另写 `work/release/release-notes.md`，说明变更、已知限制、安装入口及哪些检查尚未完成。

在附件定稿后生成总校验清单；当前附件约定共 8 项：应用 ZIP、本项目源码、两份依赖源码、两份依赖摘要、构建信息和总校验清单。

```sh
(
  cd work/release
  shasum -a 256 *.zip *.tar.gz *.sha256 BUILD_INFO.json > SHA256SUMS.txt
  shasum -a 256 -c SHA256SUMS.txt
)
```

## 4. 草稿、下载复核与公开

```sh
gh release create "$release_tag" --verify-tag --draft --prerelease \
  --title "$release_tag · build $release_build · 社区预览版" \
  --notes-file work/release/release-notes.md
gh release upload "$release_tag" work/release/*.zip work/release/*.tar.gz \
  work/release/*.sha256 work/release/BUILD_INFO.json work/release/SHA256SUMS.txt
gh release download "$release_tag" --dir work/release-download
(
  cd work/release-download
  shasum -a 256 -c SHA256SUMS.txt
)
```

下载目录应事先不存在。将下载的清单与本地已验证的 `SHA256SUMS.txt` 比较，确认所有附件齐全、大小与摘要一致；解压下载的应用，核对版本、架构、许可证及签名；检查下载的项目源码与标签提交一致。检查 Release 正文、README、安装与反馈链接后，才执行：

```sh
gh release edit "$release_tag" --draft=false --prerelease
```

公开后，用未登录的访问方式检查仓库、Release 和附件下载入口。当前 CI 不会自动执行以上发布命令。

## 许可与后续贡献

自己发布和接收贡献均应遵循现有 [LICENSE](../LICENSE)、[NOTICE](../NOTICE)、[第三方通知](../THIRD_PARTY_NOTICES.md) 及 [贡献权利说明](../CONTRIBUTING.md#许可证与贡献权利)。项目采用 GPL-3.0-or-later；收费、升级或增加贡献者不应成为省略对应许可和源码材料的理由。这里是维护流程，不作法律意见，也不替代逐项阅读适用许可证。
