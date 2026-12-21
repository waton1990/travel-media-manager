# 第三方组件与源码获取

旅行素材管家的原创源码和文档按 **GPL-3.0-or-later** 发布，完整条款见 [LICENSE](LICENSE)。第三方组件保留各自版权和许可证，本项目不将它们改为 GPL。

## 当前应用

0.3.4 build 15 起，应用仅使用 Swift 与 Apple 系统框架，包括公开的 ImageCaptureCore USB 媒体接口。应用不内嵌、不分发任何第三方运行库或二进制；Apple 框架由 macOS 提供，不随应用重新分发。发布前仍须检查实际包，确认无旧二进制残留。

### 内置离线城市数据

0.3.4 build 15 起，应用资源包含 `offline-cities.txt`（约 8.7 MB，237,873 个地点，覆盖 246 个国家／地区），用于在本机按坐标匹配最近地点：

- ** GeoNames cities500** — 人口约 500 以上或作为行政中心的地点名称、坐标、人口、国家代码及行政区代码。数据来自 [GeoNames](https://www.geonames.org/)，按 [Creative Commons Attribution 4.0 International (CC BY 4.0)](https://creativecommons.org/licenses/by/4.0/) 许可使用。数据文件在本项目中经过筛选与压缩格式整理。
- **Unicode CLDR** — 简体中文国家／地区名称来自 CLDR `zh-Hans` 数据（Unicode License v3，见 [Unicode CLDR](https://cldr.unicode.org/)）；中国香港、中国澳门、中国台湾名称按项目规范标注。
- ** GeoNames admin1 codes** — 行政区英文名称与代码映射。

该数据仅为本机查询用的文本资源，不包含可执行代码；查询不上传坐标，联网补查为默认关闭的可选功能。

## 历史版本

build 12 及更早的发行物曾内嵌由 PyInstaller 打包的 Python USB 组件（pymobiledevice3、Pillow、cryptography 等）。这些组件的锁定版本、源码获取方式与上游许可证原文，随对应 Git 标签（`v0.3.1` 及更早）的 `third-party/` 目录和 [GitHub Releases](https://github.com/waton1990/travel-media-manager/releases) 保留。当前仓库不再携带这些构建材料；若单独使用、修改或重新分发旧组件，仍须遵守其原有许可。

## 许可证与贡献

贡献代码即按 GPL-3.0-or-later 提供，详见 [CONTRIBUTING.md](CONTRIBUTING.md) 与 [LICENSE](LICENSE)。
