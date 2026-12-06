# LookLook 参考代码来源与许可证记录

> 版本：1.0
> 记录日期：2026-12-06
> 用途：记录本轮质量收敛中实际阅读过的开源实现、其许可证、借鉴边界与处置方式。
> 关联：`docs/LOOKLOOK_MASTER_EXECUTION.md`、`docs/THIRD_PARTY.md`

---

## 0. 为什么要单独记这份

本轮审计读了 8 个外部仓库。如果不记录"读了什么、借了什么、有没有复制"，会出现两个后果：

1. 后续维护者无法判断某段代码是自研还是改编，出问题时无法追溯；
2. 参考仓库一旦进入产品仓库或构建产物，可能触发许可证义务。

---

## 1. 法律边界（先说清楚，避免两种错误）

**错误一：读了 GPL 代码就必须开源。**
不成立。阅读、理解、学习算法思想本身不产生开源义务。著作权保护的是具体表达，不是思想、算法、功能需求。

**错误二：只要重写一遍就没有风险。**
也不成立。如果重写版本在结构、命名、注释、异常处理顺序、常量组织上与原文实质性相似，仍可能被认定为改编，从而触发 GPL 义务。

**因此本项目的执行原则：**

1. **可以读**：为了理解"它解决了什么问题、用了什么思路"。
2. **不可以抄**：不复制代码片段、注释、常量表、测试素材、字体、图标。
3. **先规格后实现（clean-room）**：借鉴某个思路时，先写一份只描述行为、接口、输入输出、边界条件的规格文档；实现阶段只看规格与公开规范（如 GIF89a 规范、Apple 文档），不回看源码。
4. **记录在先**：实现前先在本文件登记"借鉴了什么"，而不是事后补。
5. **有疑问就不做**：拿不准是否构成改编时，改用公开规范自行设计，或向用户报告。

---

## 2. 参考仓库清单

所有仓库均为 `--depth 1` 浅克隆，位于仓库内 `开源项目/` 目录（537MB，未纳入版本控制，待迁移，见第 4 节）。

| 项目 | 仓库 | 研究提交 | 提交日期 | 许可证 | 体量 | 是否读过源码 |
|---|---|---|---|---|---|---|
| macshot | github.com/sw33tLie/macshot | `4d48901` | 2026-11-24 | **GPL-3.0** | 292 Swift 文件 / 87,331 行 | 是（部分文件） |
| Tools3000 | github.com/yuan278501381/Tools3000 | `baa2704` | 2026-12-06 | **GPL-3.0** | 220 cpp / 271 h | 是（部分文件） |
| ScreenCap | github.com/8tp/ScreenCap | `9fd5be5` | 2026-03-11 | MIT | 7,530 行 Swift | 是（3 个文件） |
| Lenscap | github.com/rutmehta/Lenscap | `ff63bf8` | 2026-11-04 | MIT | 12,690 行 Swift | 是（3 个文件） |
| snapper | github.com/nickshatilo/snapper | `deb37e2` | 2026-11-10 | MIT | 11MB | 否（仅结构） |
| snaplet | github.com/jo9900/snaplet | `93ceb6d` | 2026-09-15 | MIT | 928KB | 否 |
| shotty | github.com/uuu4/shotty | `c9310b5` | 2026-08-28 | MIT | 14MB | 否 |
| open-ss | github.com/hasanharman/open-ss | `d0a427a` | 2026-07-07 | **无 LICENSE** | 4.6MB | 否 |
| shotnix | github.com/signingup/shotnix | `d404e34` | 2026-09-27 | MIT | 27MB | 否 |

说明：

- `open-ss` 无许可证文件，按"未授权"处理，不阅读、不借鉴、不使用。
- `shotnix` 仓库无主语言标识，内容与描述不符，判定为证据不足，不采用。
- 单测与回归中不引用任何参考仓库的素材。

---

## 3. 逐项借鉴记录

### 3.1 macshot（GPL-3.0）

| 字段 | 内容 |
|---|---|
| 实际阅读文件 | `Capture/ScrollFrameMatcher.swift`（部分）、`Capture/ScrollStitcher.swift`（注释与方法清单）、`Capture/ScrollFrameAnalyzer.swift`（开头）、`Capture/GIFEncoder.swift`（部分）、`Capture/GIFExporter.swift`（全文）、`Capture/RecordingSessionStore.swift`（全文）、`Capture/CursorTelemetry.swift`（结构）、`Services/VisionOCR+Routing.swift`（全文）、`Services/OCRServiceClient.swift`（开头）、`UI/Tools/NumberToolHandler.swift`（全文）、`UI/Tools/LoupeToolHandler.swift`（开头）、`Model/Annotation.swift`（开头） |
| 借鉴的思路 | 1. GIF89a 增量写盘：边读边写、帧数据不累积；2. 变化区域差分 + 相同帧延长延时；3. 逐帧局部调色板；4. 录制会话目录 + `session.plist` 状态、媒体文件不自动删除；5. OCR 出进程 + 软/硬超时 + fast 回退 + 进程重建；6. 步骤编号按"现有最大值 +1"取值；7. 每个标注工具一个独立 Handler；8. 滚动匹配中的固定侧栏列投票、动态区域整块粘贴 |
| 是否复制代码 | **否** |
| 是否复制注释/常量/素材 | **否** |
| 处置 | 仅作为思路来源。落地前先写规格（见 `LOOKLOOK_MASTER_EXECUTION.md` P1/P2/P3/P5），按公开规范独立实现 |
| 特别提示 | 该项目的 95 个测试文件、字体、图标、预设色板均不得参考复制 |

### 3.2 Tools3000（GPL-3.0，C++/Windows）

| 字段 | 内容 |
|---|---|
| 实际阅读文件 | `src/capture/ScrollCapture.cpp`（算法关键词与结构）、`src/capture/BeautyShell.h`（开头）、`src/capture/InPlaceTranslateEngine.cpp`（开头与函数清单）、`src/capture/RecordEncodeWorker.cpp`（部分）；`src/ocr/*` 仅看体积 |
| 借鉴的思路 | 1. 长截图多带模板投票 + 双轨一致性（全行统计 + 有效纹理行 ZNCC）；2. 重复段门禁（内点率 + ZNCC 双阈值）防止周期性内容误配；3. 美化两形态互斥（画布衬底 / 窗口外壳）+ 预览导出同源；4. 原位翻译的成本构成：字体拟合、擦除重绘、标识符防火墙 |
| 是否复制代码 | **否**（依赖 OpenCV 与 Win32/D2D，技术上也无法直接移植到 AppKit） |
| 处置 | 仅用于确认算法方向与工作量量级；具体阈值不照搬，需在自有素材上重新标定 |
| 特别提示 | 该项目含 1,153 行的擦除修补管线，用户已明确不做智能擦除，不得引入 |

### 3.3 ScreenCap（MIT）

| 字段 | 内容 |
|---|---|
| 实际阅读文件 | `Sources/Tools/ColorPicker.swift`（全文）、`Sources/Capture/GIFExporter.swift`（全文）、`Sources/Editor/BackgroundTool.swift`（结构） |
| 借鉴的思路 | 1. 取色器交互：8 倍放大镜、像素网格、HEX/RGB、点击即复制；2. 美化参数集：留白、圆角、阴影、比例预设、渐变；3. GIF 解码阶段用 `maximumSize` 让框架按目标尺寸解码 |
| 是否复制代码 | **否** |
| 处置 | 交互参考；取色实现改为从冻结截图位图采样，不采用其"每 16ms 重新抓全屏"的做法（该做法会吸到工具栏，且多屏坐标依赖主屏高度翻转） |

### 3.4 Lenscap（MIT）

| 字段 | 内容 |
|---|---|
| 实际阅读文件 | `Sources/Lenscap/Capture/ImageStitcher.swift`（全文）、`Capture/OCRService.swift`（全文）、`Recording/GIFExporter.swift`（全文） |
| 借鉴的思路 | 无直接借鉴。用于确认"一维行剖面匹配 + 单张大画布"在长截图场景下的能力上限 |
| 是否复制代码 | **否** |
| 处置 | 不采用。其拼接器仅 148 行、不处理固定区域；其 OCR 仅拼整行文本、无字符坐标；其 GIF 与现有实现同源 |

### 3.5 其余仓库

`snapper`、`snaplet`、`shotty`、`shotnix`、`open-ss`：仅做存在性与结构核查，未阅读实现，**无任何借鉴**。

---

## 4. 目录处置状态

| 项 | 状态 |
|---|---|
| 当前位置 | `/Users/liu/Documents/looklook/开源项目/`（在 git 工作区内，未跟踪） |
| 体积 | 537MB（其中 Tools3000 约 439MB） |
| 是否已纳入版本控制 | 否（`git status` 显示为未跟踪） |
| 风险 | 一旦执行 `git add -A` 会进入提交历史，包含 GPL-3.0 全量源码 |
| 计划处置 | 迁移到仓库外的独立研究目录，并在 `.gitignore` 保留 `开源项目/` 作为双保险 |
| 迁移前置检查 | 目标目录不存在、各仓库 `.git` 完整、`git status` 无其他未跟踪文件被误伤 |
| 执行时机 | P0 阶段，需用户批准后执行 |

---

## 5. 禁止事项

1. 不把任何参考仓库提交进 LookLook 产品仓库，也不放进构建产物、安装包、Release 资产。
2. 不复制参考仓库的代码、注释、常量表、测试夹具、字体、图标、预设配色。
3. 不在未登记本文件的情况下借鉴新思路。
4. 不引入 GPL/AGPL 库到产品链接中（已排除：gifski AGPL、gifsicle GPL-2.0、ShareX GPL-3.0、macshot GPL-3.0、Tools3000 GPL-3.0）。
5. 不以"改名/改格式/改语言"方式规避许可证。

---

## 6. 变更记录

| 日期 | 变更 |
|---|---|
| 2026-12-06 | 建立本文件；登记 9 个仓库的研究提交与许可证；记录 4 个仓库的实际阅读范围与借鉴边界 |
