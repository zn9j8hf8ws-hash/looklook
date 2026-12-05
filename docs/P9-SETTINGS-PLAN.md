# LookLook P9 设置页面方案

版本：**V2.2**（已实施，2026-12-05）
性质：方案 + 实施记录。代码已改，验收见 `docs/ACCEPTANCE.md` AC-SET。

### 实施后的偏差（以代码为准）

| 方案 | 实际 | 原因 |
| --- | --- | --- |
| 输出预设三档（日常/轻量/高清） | **两档**：日常 PNG / 轻量 JPEG 0.75 | 只有 PNG/JPEG 两种格式时，「高清 PNG」和「日常 PNG」参数完全相同，两个按钮做同一件事就是假选项 |
| 预览与导出「像素差阈值」比对 | 改为「共用 `AnnotationRenderSpec` + 墨迹包围盒比对」 | 两套渲染器坐标系与缩放不同，逐像素相同需要合并渲染器（大重构）；包围盒比对已能抓住位置/粗细漂移 |
| 诊断摘要含版本 + 权限布尔 | 一致 | — |
| `quickSaveDirectory` 为空 = 系统图库 | **实际是「桌面」** | 代码一直是桌面（`desktopDirectory`），方案里写错了，已在设置页文案改正 |
| 设置窗口 680 宽 | **720 宽** | 标注页内容最小宽约 528pt，680 会在切页时把窗口顶宽到 715 并跳变 |
角色：总监（我） / 副总监（虚拟）

---

## 决策记录（V1 → V2.1）

| # | 事项 | 结论 |
| --- | --- | --- |
| D1 | 分组 | 7 组保留，原「工具条」页并入「标注」页 |
| D2 | 快捷键冲突检测 | **不做**。只留一项填表校验：两个快捷键填成同一个时拒绝保存 |
| D3 | 录屏快速设置 | **录制中浮条**（复用 `RecordingHUD`），⌥R 直接开录不变 |
| D4 | 画笔样式 | **4 种全做**：标准 / 荧光 / 虚线 / 柔光 |
| D5 | 录屏帧率 | **15 / 30 / 60** 全开；60 需实测通过才上线 |
| D6 | 输出格式 | 只做 PNG / JPEG，不加 WebP/HEIC |
| D7 | 截图后动作 | 单选（复制/保存/贴图/无）+ 独立开关「同时存一份到默认文件夹」，默认关 |
| D8 | 外观 | 只做只读文案，不做控件（现状无 `NSApp.appearance` 赋值，已跟随系统） |

> 我复盘后撤销了 V2.0 的两条建议：砍柔光（虚线本来就要改渲染器，柔光边际成本为负）、砍 15fps（成本为零，我原来的理由是体验偏好不是技术风险）。

---

## 0. 三句话结论

1. 现有 20 个业务配置项**全部有真实消费点**，无一是纯摆设。P9-02「修复失效设置」实际无活可干，真正该补的是三处能力缺口：标注默认样式未持久化、录屏帧率写死 30、GIF 参数写死。
2. 7 个分组里的「工具条」只有两个字段（是否显示选择工具、图标大小），独立成页信息密度过低，并入「标注」。
3. **P9 要求的「预览与实际绘制走同一套渲染」当前不成立**：项目里本来就有两个渲染器（`AnnotationPreviewDrawer` 屏幕 / `AnnotationRenderer` 导出）。合并两者是大重构，违反「不做无必要重构」。最小方案是预览用屏幕侧渲染器 + 加一致性自检。

---

## 1. 现状审查（P9-00）

### 1.1 页面结构

`SettingsWindow.swift` 821 行，纯 AppKit 手写（左侧 `NSTableView` 导航 + 右侧 `FlippedView` 滚动卡片），无 SwiftUI 表单。`SettingsPage` 枚举 7 页：`general / shortcuts / capture / toolbar / output / recording / diagnostics`。

P8 视觉资产必须原样保留：`Theme.Palette`（全部是 `NSColor(name:dynamicProvider:)`，随系统深浅色自动切换）、`HUDSurface`、`HairlineBorder`、`Theme.Typography`。

### 1.2 配置字段清单

落盘 `settings.json`，原子写入，损坏备份 `corrupt-*.json` 后回默认。`AppSettings.schemaVersion = 5`，每个子 struct 都有逐字段 `decodeIfPresent`，缺字段不整份判损坏。

| 字段 | 默认 | 消费点 | 生效 | 结论 |
| --- | --- | --- | --- | --- |
| `launchAtLogin` | false | LoginItem | 立即 | 已完成 |
| `showPermissionWarnings` | true | 启动检查 | 立即 | 已完成 |
| `showSelectionTool` | true | 工具条构建 | 下次截图 | 已完成 |
| `iconSize` | 28 | 工具条/面板尺寸（17 处） | 下次截图 | 已完成 |
| `dimOutsideSelection` | true | 覆盖层绘制 | 立即 | 已完成 |
| `dimOpacity` | 0.35 | 覆盖层绘制 | 立即 | 已完成 |
| `showAnchors` | true | 八点手柄 | 立即 | 已完成 |
| `showSizeHint` | true | 尺寸提示 | 立即 | 已完成 |
| `autoDetectWindow` | true | 窗口捕捉 | 立即 | 已完成 |
| `rememberLastSelection` | false | 起始选区 | 下次截图 | 已完成 |
| `playSoundOnCopy` | false | 复制音效 | 立即 | 已完成 |
| `captureMouseCursor` | false | 取图 | 下次截图 | 已完成 |
| `imageFormat` | png | 保存/导出 | 下次保存 | 已完成 |
| `namingTemplate` | 模板 | 保存命名 | 下次保存 | 已完成 |
| `jpegQuality` | 0.9 | 编码 | 下次保存 | 已完成 |
| `quickSaveDirectory` | nil | 保存路径 | 下次保存 | 已完成 |
| `systemAudio` | true | 录屏采集（21 处） | 下次录制 | 已完成 |
| `microphone` | false | 录屏采集（39 处） | 下次录制 | 已完成 |
| `showCursor` | true | 录屏采集（14 处） | 下次录制 | 已完成 |
| `clickHighlight` | true | 点击高亮（15 处） | 下次录制 | 已完成 |

> 统计口径：排除 `Settings.swift` 后对 `looklook/` 全量计数，最低 1，最高 39。

### 1.3 真实缺口

| 缺口 | 证据 | 影响 | 分类 |
| --- | --- | --- | --- |
| 标注默认样式不持久化 | `CaptureSession.styles` 是内存字典，会话初始化成 `.default(for:)` | 设置页无法提供「默认画笔/箭头」，只能截图内临时调 | 需开发 |
| 无画笔样式概念 | `AnnotationStyle` 只有 color/lineWidth/filled/smoothing | 荧光/虚线/柔光无字段 | 需开发 |
| 箭头只有头部三态 | `ArrowHead{solid, hollow, line}`，无「虚线杆/双线杆」 | P9 的 4 种箭头：其中 2 种要新增杆型 | 需开发 |
| 两个渲染器 | `AnnotationPreviewDrawer`（屏幕，y 向上）/ `AnnotationRenderer`（离屏导出，按像素） | 预览与导出可能不一致 | 风险，需自检 |
| 录屏帧率写死 | `RecordingSession.swift:166` `timescale: 30` | 15/60 无法开放 | 需开发 |
| 录制质量/码率无参数 | 采集配置无 bitrate | P9 的「录制质量」无底层 | **不做** |
| GIF 参数写死 | `GIFExporter.Options`：fps 10 / maxWidth 720 / 无限循环 | 可开放，但受内存预算限制 | 可开放 |
| 无「恢复默认」 | 全文件无 reset 逻辑 | P9 要求分组/全局恢复 | 需开发 |
| 设置页无版本号 | 只有 `--version` 和窗口标题 | 诊断页应有 | 小改 |

### 1.4 P8 依赖（不能碰）

导航表 + 卡片滚动容器、`Theme` 三种 Surface、`HairlineBorder`、`SettingsPage` 的 `title/subtitle/group/icon` 四属性。新分组只能扩枚举。

---

## 2. 参考项目（24 个）

> 标「文档级」= 只核对官方文档/设置截图；「源码级」= 看过仓库结构或配置样例。未引入任何依赖。

| # | 项目 | 可借鉴的具体做法 | 是否合适 | 成本 |
| --- | --- | --- | --- | --- |
| 1 | **Flameshot** | 四页分组；界面透明度、按钮可见性、保存路径、文件名模板、工具全可绑键 | 分组思路可用；工具按钮可见性对 12 图标工具条有用 | 中 |
| 2 | **ShareX** | 截图后任务链、格式与 JPEG 质量、按体积自适应 | 只借「后动作」；任务链过重不适合 | 小 |
| 3 | **Greenshot** | 输出目的地勾选、文件名 pattern | 我们已有 pattern，无需再抄 | 小 |
| 4 | **Kap** | 录制前浮条选区域；偏好里 format/quality/fps/audio/cursor | **录制入口旁的轻参数**正是方向 | 中 |
| 5 | **Gifski** | 质量滑块 + 尺寸 + 帧率 + 循环，即显体积 | 尺寸/帧率可借，质量滑块不做 | 小 |
| 6 | **ScreenToGif** | 录制器/编辑器/输出三套设置，参数极细 | **反面**：普通用户看不懂 | 不做 |
| 7 | **OBS** | 简单/高级输出模式、编码器、码率、FPS | **反面**：设置比功能还重 | 不做 |
| 8 | **ksnip** | Settings 分 Editor/Annotator/Image Grabber；默认工具、默认颜色、默认线宽 | 与 P9-03 同构，最直接的参考 | 小 |
| 9 | **Snipaste** | 输出（复制/保存/格式/质量）、截图行为、贴图 | 「后动作」只做单选 + 保存开关 | 小 |
| 10 | **CleanShot X** | 截图后 Quick Access 浮层、60fps、系统声+麦克风 | Quick Access 是重交互，不做；录制分层可参考 | 参考 |
| 11 | **Shottr** | 极简设置：快捷键、保存位置、格式、缩放、OCR | 验证「设置少也能好用」 | 参考 |
| 12 | **Xnip** | 滚动截图、贴图 | 与本轮无关，仅分组对照 | 不做 |
| 13 | **iShot** | OCR、长截图、贴图、录制，设置少 | 同上 | 不做 |
| 14 | **PicPick** | 20+ 页全量设置 | **反面**：功能堆砌 | 不做 |
| 15 | **Snagit** | 编辑器 + 输出 + 分享 | 反面 | 不做 |
| 16 | **Lightshot** | 几乎无设置 | 参考「默认值要合理」 | 参考 |
| 17 | **Monosnap** | 云端账户体系 | 不做（无云同步） | 不做 |
| 18 | **Shotsmith** | Settings/Shortcuts/Presets/Destinations/命名模板 | Presets 与 Destinations 结构可借 | 小 |
| 19 | **macshot** | 截图与录屏设置、PNG/JPEG、录屏参数、GIF | 录屏与 GIF 项可对照 | 中 |
| 20 | **QuickShot** | 样式预设、默认样式、外观 | 与「样式预设」同构 | 小 |
| 21 | **DrawPen** | 快捷键、颜色、线宽、工具条位置、界面元素 | 借「每工具默认线宽」，工具条位置不做 | 小 |
| 22 | **Annotatr** | 每工具独立颜色/粗细/字号/箭头，配置可导出 JSON | 验证「每工具独立记忆」方向正确 | 小 |
| 23 | **Tensaku** | `config.toml` 偏好 / `state.toml` 编辑态，明确不是第二套偏好层 | **临时参数不写全局**的最佳先例 | 小 |
| 24 | **KAShot** | 三平台共用 JSON 设置 | 单平台无价值 | 不做 |

**采纳结论**：只借 4 类——① 每工具默认样式（ksnip/Annotatr）② 后动作（ShareX/Snipaste）③ 三档输出预设（Shotsmith/QuickShot）④ 录制入口旁轻参数（Kap）。其余不引。

---

## 3. 二十轮辩论（摘要）

| 轮 | 议题 | 结论 |
| --- | --- | --- |
| 1–2 | 分组数量 / 工具条独立页 | 工具条并入标注，标注页内用三个卡片分段 |
| 3 | 工具键是否开放配置 | 否。工具键只在截图窗口内有效，开放要处理 12 键冲突，收益低 |
| 4 | 快捷键冲突检测 | 系统级做不到；**用户最终决定整块不做**，只留重复校验 |
| 5 | 记住上次选区 | 默认关，与既定要求一致 |
| 6 | 后动作单选还是多选 | 单选 + 「同时保存」开关（V2.1 定稿） |
| 7–8 | 画笔/箭头数量与头部尺寸 | 4+4；取消粗细档；头部尺寸 = max(8, lineWidth×4) |
| 9 | 预览是否实时渲染 | 共享渲染 + 缓存位图，禁止另写一套 |
| 10 | 颜色/粗细/样式是否捆绑 | 禁止，单测断言切样式不改 color/width |
| 11 | 参数记忆层级 | 三层：全局默认 / 工具记忆 / 会话临时（临时不落盘） |
| 12 | 是否加 WebP/HEIC | 不加 |
| 13 | 输出预设 | 三档只读预设 + 参数可改，不做管理器 |
| 14 | 文件名模板 | 先核对占位符清单，只补说明，不新开发 |
| 15–16 | 帧率 / 录制质量 | 15/30/60 全开（60 待实测）；质量档不做（无码率控制） |
| 17 | 快速设置位置 | 录制中浮条，复用 `RecordingHUD`，不动启动流程 |
| 18 | GIF 参数 | fps 8/10/12、宽度 480/720，超预算明确报错 |
| 19 | 诊断内容 | 只含版本/系统版本/权限布尔/配置版本，不含内容与窗口标题 |
| 20 | 恢复默认 | 分组 + 全部，二次确认，保留 schemaVersion |

---

## 4. 最终设置页面结构

### 4.1 通用
- **外观：跟随系统**（只读文案。全项目无 `NSApp.appearance` 赋值，`Theme` 用动态 `NSColor` 自适应深浅色，做成下拉就是单选项假设置）
- 开机启动（默认关，立即生效）
- 权限提醒（默认开）
- 配置文件位置（只读 + 在 Finder 中显示）
- 恢复本组默认值
- 恢复全部设置（二次确认）
- 页脚：版本号、生效说明（即时 / 下次截图 / 下次保存 / 下次录制）

### 4.2 快捷键
- 截图快捷键（默认 ⌥L，点击录入）
- 录屏快捷键（默认 ⌥R）
- **唯一校验**：两项填成同一个键时拒绝保存并提示「已被截图占用」
- 恢复默认快捷键
- 只读表：截图窗口内既有快捷键（Esc / ⌘C / ⌘A / ⌘Z / ⇧⌘Z / 双击复制）

> 不做冲突检测、不做冲突提示、不承诺「不允许保存系统冲突的键」。

### 4.3 截图
- 选区外调暗（开）+ 透明度（0.1–0.8，默认 0.35）
- 显示八点手柄
- 显示尺寸提示
- 自动识别窗口
- 记住上次选区（默认关）
- 捕获鼠标指针（默认关）
- 复制音效（默认关）
- **截图完成后**：单选 复制 / 保存 / 贴图 / 无（默认复制）
- **同时存一份到默认文件夹**（默认关，仅在动作为「复制」或「贴图」时显示）

### 4.4 标注（合并原「工具条」）

**卡片 A · 默认样式**
- 画笔：标准 / 荧光 / 虚线 / 柔光
- 箭头：标准圆角 / 实心圆角 / 虚线圆角 / 双线圆角
  - **默认选中「实心圆角」**——这是现状外观（`ArrowHead.solid`），改成别的会让所有老用户升级后箭头变样
  - 全部圆角端点与连接；头部尺寸随线宽 `max(8, lineWidth×4)`
- 默认颜色：画笔、箭头各一组（色板取 `Theme`）
- 默认粗细：1–50pt，滚轮仍可在截图内无级调
- 预览：右侧 44×28 缩略图，用 `AnnotationPreviewDrawer` 真实渲染 + 位图缓存

**卡片 B · 工具条**
- 显示选择工具
- 图标大小（24–36）

**卡片 C · 行为说明**（只读）
- 「同一张截图内各工具参数各自记忆；新截图从默认值重新开始」

**预览一致性**：`AnnotationPreviewDrawer`（屏幕）与 `AnnotationRenderer`（导出）是两套实现。不合并（大重构），改为加一个自检：同一份 `AnnotationObject` 分别走两条路径渲染 64×32，像素差超过阈值即测试失败。这条进 P9-03 验收。

### 4.5 输出
- 默认目录（选择器 + 「系统图库」）
- 格式：PNG / JPEG
- JPEG 质量（仅 JPEG 显示，0.6–1.0，默认 0.9）
- 输出预设：日常截图（PNG）/ 轻量图片（JPEG 0.75）/ 高清图片（PNG）——点击只写入上面三项
- 文件名模板：先核对占位符（日期/时间/前缀/编号），支持就补说明文案，不支持列入 P9.1

### 4.6 录屏
- 帧率：15 / 30 / 60（默认 30）。15 标注「体积小，快速动作略顿」；60 需实测掉帧与体积达标才上线
- 系统声音（默认开）
- 麦克风（默认关）
- 鼠标指针（默认开）
- 点击高亮（默认开）
- GIF：fps 8/10/12、宽度 480/720（导出时生效，超内存预算明确报错）
- **录制中浮条**：复用 `RecordingHUD`，显示当前帧率/声音状态 + 停止/暂停；参数改动不影响当前录制
- 不做：录制质量档、码率

### 4.7 权限与诊断
- 屏幕录制 / 麦克风 / 辅助功能：真实状态（已授权 / 未授权 / 需重启）
- 「前往系统设置」×3
- 重新检查
- 版本号（ShortVersion + Build + 构建时间）
- 复制诊断摘要（仅版本/系统版本/权限布尔/配置 schema 版本，无内容、无窗口标题）

---

## 5. 明确不做

截图历史/浏览器、OCR 历史、云同步、插件、主题编辑器、多主题、WebP/HEIC、录制质量与码率、快捷键冲突检测、样式收藏、局部放大镜、序号/尺寸标注、文字底色、铅笔纹理、per-tool 全局快捷键、预设管理器、工具条位置自定义、后台遥测。

---

## 6. 实施计划

| 阶段 | 内容 | 预估 |
| --- | --- | --- |
| P9-01 | 分组调整、条目重排、恢复默认 | 1–1.5 天 |
| P9-02 | 配置补齐（schema 6）：标注默认样式、后动作、帧率、GIF | 1.5 天 |
| P9-03 | 画笔 4 种 + 箭头 4 种 + 预览 + 一致性自检 | 2.5–3 天 |
| P9-04 | 输出预设、JPEG 条件显示、录制浮条、GIF 参数 | 1.5 天 |
| P9-05 | 权限真实状态 + 诊断摘要 | 0.5 天 |
| P9-06 | 全量测试 + 迁移回放 + 回归 | 1 天 |

### 6.1 P9-01/02 文件级改动清单

| 文件 | 改动 |
| --- | --- |
| `looklook/Core/Settings.swift` | `schemaVersion` 5→6；`CaptureSettings` 增 `afterCaptureAction = "copy"`、`saveCopyAlongside = false`；新增 `AnnotationDefaults`（penStyle/penColor/penWidth/arrowPreset/arrowColor/arrowWidth）；`RecordingSettings` 增 `frameRate = 30`、`gifFPS = 10`、`gifMaxWidth = 720`；全部 `decodeIfPresent` |
| `looklook/UI/SettingsWindow.swift` | `SettingsPage` 去掉 `toolbar`、加 `annotate`；通用页加恢复按钮与页脚；快捷键页删冲突 UI；截图页加两行；标注页三卡片；输出页预设；录屏页帧率；诊断页版本号 |
| `looklook/Annotate/AnnotationStyle.swift` | 新增 `PenStyle`、`ShaftStyle`、`ArrowPreset`（4 预设映射 head + shaft）；`AnnotationStyle` 增 `penStyle`、`shaftStyle`；默认值保持现状外观 |
| `looklook/Annotate/AnnotationRenderer.swift` + `AnnotationPreviewDrawer.swift` | 虚线（`setLineDash`）、双线（双路径偏移）、柔光（shadow blur）、荧光（alpha 0.35 + 宽度×2.2） |
| `looklook/Capture/CaptureSession.swift` | `styles` 初始化读 `AnnotationDefaults`；结算按 `afterCaptureAction` + `saveCopyAlongside` 分流 |
| `looklook/Record/RecordingSession.swift` | `timescale` 改读 `settings.frameRate` |
| `looklook/Record/GIFExporter.swift` | `Options` 默认值读设置；上限 480/720 与 12fps |
| `looklook/Record/RecordingHUD.swift` | 加帧率/声音只读显示 |
| `Tests/SettingsMigrationTests.swift`（新增） | 旧 v5 → v6，缺字段回默认、不丢值 |
| `Tests/AnnotationStyleTests.swift`（新增/扩展） | 切样式不改 color/width；4 种箭头头部尺寸；双渲染器像素一致性 |

---

## 7. 风险

1. **两个渲染器不一致**：虚线/双线/柔光要两边同时实现，遗漏任一侧就是「预览一套、导出另一套」。用像素差自检兜住。
2. **默认值改外观**：箭头默认必须是「实心圆角」，画笔默认必须是「标准」，否则老用户升级后所有标注变样。
3. **schema 6 迁移**：新增字段全部 `decodeIfPresent`，并用真实旧配置回放一次。
4. **60fps**：无码率控制，体积可能翻倍、编码可能掉帧；未实测达标不上线。
5. **GIF 内存**：1080 宽 + 15fps 会撞注释里的 5.4GB 峰值，UI 不给这两个组合。
6. **恢复默认**：必须同时重置内存态与磁盘态，否则「界面回默认、实际没变」。

---

## 8. 已定 / 待实测

已定：D1–D8 全部。

待实测才能定：60fps 是否上线（依赖掉帧率与体积数据）；文件名模板占位符是否已支持。

---

## 9. 参考链接

- Flameshot 配置项：https://flameshot.org/docs/advanced/configuration/ ，快捷键 https://flameshot.org/docs/guide/key-bindings/
- ShareX 任务设置：https://getsharex.com/changelog#v22.0.0 ，动作 https://getsharex.com/actions
- Annotatr（每工具颜色/粗细/箭头）：https://dennisrongo.github.io/annotatr/
- Tensaku（config 与 state 分层）：https://crates.io/crates/tensaku/0.28.0
- DrawPen（快捷键/颜色/线宽）：https://drawpen.app/
- KAShot（跨平台共用 JSON）：https://kashot.org/
