# THIRD_PARTY_NOTICES · looklook

> 规则：引入前读仓库根 LICENSE 原文；记录版本、来源、许可证、是否修改、是否随二进制分发。
> 当前分发形态：本地开发构建，未对外分发。

---

## 已引入依赖

### KeyboardShortcuts 2.3.0

| 项 | 内容 |
|---|---|
| 用途 | 全局快捷键注册与用户录制 UI |
| 来源 | https://github.com/sindresorhus/KeyboardShortcuts |
| 版本 | 2.3.0（revision `045cf174010beb335fa1d2567d18c057b8787165`） |
| 许可证 | MIT |
| 引入方式 | Swift Package Manager，静态链接进 App |
| 是否修改 | 否 |
| 分发风险 | 低；MIT 允许闭源分发，需保留版权与许可声明 |
| 备注 | 官方说明支持沙盒应用；本项目尚未启用沙盒，若启用需复测热键注册 |

---

## 已评估但未引入

### ImageOptim/gifski

| 项 | 内容 |
|---|---|
| 计划用途 | 高质量 GIF 编码（P6 备选） |
| 许可证 | **AGPL-3.0-or-later**（不是 MIT），另有商业授权 |
| 结论 | 闭源分发前不得直接集成；P6 先用系统 ImageIO 做质量/体积基准，不达标再决定商业授权或等价方案 |
| 状态 | 未引入 |

### 其它参考项目（仅交互与架构参考，未复制代码）

| 项目 | 许可证（仓库页面声明） | 用法 |
|---|---|---|
| 8tp/ScreenCap | MIT | 参考功能组织方式，未取代码 |
| nickshatilo/snapper | MIT | 参考模块边界，未取代码 |
| EKIKOUKA/macOS_ScreenShot | 未核实（为 macshot fork） | 仅竞品交互参考，未取代码 |

> 以上"仅参考"不构成许可证义务，但若后续复制任何文件或片段，必须先补做许可证审查并更新本文件。

---

## 系统框架

ScreenCaptureKit、Vision、ImageIO、AVFoundation、AppKit、SwiftUI 均为 Apple 系统框架，随系统分发，不单独列许可证。
