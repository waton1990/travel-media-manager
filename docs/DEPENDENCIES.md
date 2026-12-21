# 依赖与许可

## 当前依赖范围

0.3.3 build 14 起，主应用仅使用 Swift 与 Apple 系统框架（Foundation、SwiftUI、AVFoundation、ImageCaptureCore、ImageIO、CoreLocation 等）。应用不内嵌 Python，也不打包任何第三方运行库；Apple 框架由 macOS 提供，不随应用重新分发。0.3.2 build 13 同样仅使用这些系统框架；“本机拍摄／待确认／已排除”来源判定只读取系统已提供的公开元数据，没有引入新的第三方组件或数据源。

构建与测试另需：包含 Swift Testing 的 Xcode 或 Command Line Tools，以及用于打包、校验脚本的 Python 3（仅标准库）。它们是开发工具，不进入发行包。

## 许可

本项目源码按 **GPL-3.0-or-later** 发布，见 [LICENSE](../LICENSE) 与 [NOTICE](../NOTICE)。构建产物包含本项目 `LICENSE`、`NOTICE`、`THIRD_PARTY_NOTICES.md`。

## 历史组件

build 12 及更早版本内嵌的 Python USB helper 及其第三方依赖的锁文件、源码清单与许可证原文，保留在对应 Git 标签（`v0.3.1` 及更早）和 GitHub Releases 中，当前 HEAD 不再维护。需要重建旧版时检出对应标签。
