# 第三方组件与源码获取

旅行素材管家的原创源码和文档按 **GPL-3.0-or-later** 发布，完整条款见 [LICENSE](LICENSE)。第三方组件保留各自版权和许可证，本项目不将它们改为 GPL。

## 当前应用

0.3.2 build 13 起，应用仅使用 Swift 与 Apple 系统框架，包括公开的 ImageCaptureCore USB 媒体接口。应用不内嵌、不分发任何第三方运行库或二进制；Apple 框架由 macOS 提供，不随应用重新分发。发布前仍须检查实际包，确认无旧二进制残留。

## 历史版本

build 12 及更早的发行物曾内嵌由 PyInstaller 打包的 Python USB 组件（pymobiledevice3、Pillow、cryptography 等）。这些组件的锁定版本、源码获取方式与上游许可证原文，随对应 Git 标签（`v0.3.1` 及更早）的 `third-party/` 目录和 [GitHub Releases](https://github.com/waton1990/travel-media-manager/releases) 保留。当前仓库不再携带这些构建材料；若单独使用、修改或重新分发旧组件，仍须遵守其原有许可。

## 许可证与贡献

贡献代码即按 GPL-3.0-or-later 提供，详见 [CONTRIBUTING.md](CONTRIBUTING.md) 与 [LICENSE](LICENSE)。
