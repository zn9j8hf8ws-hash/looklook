# DECISIONS · looklook

> 只记录会影响架构或后续阶段、且已经做出选择的决定。每条含证据与影响；未验证的推断一律写明。

---

## D-001 产品命名与标识（2026-12-04）

- **问题**：基线文档通篇为 `SnapStudio`，用户要求软件名为 looklook。
- **选择**：显示名 `looklook`（全小写）；Bundle ID `com.looklook.app`；Target/Scheme `looklook`；设置与日志目录 `~/Library/Application Support/looklook`、`~/Library/Logs/looklook`；录屏默认目录 `~/Movies/looklook`。
- **证据**：基线文档中所有产品名出现位置已按此映射；代码中不再出现 SnapStudio。
- **影响**：Bundle ID 一旦分发不可再改，改动会重置 TCC 授权。若后续需要正式上架标识，必须在上架前定稿。

## D-002 用 xcodegen 管理工程（2026-12-04）

- **问题**：`.xcodeproj` 手工维护容易冲突，AI 改工程文件易产生不可读 diff。
- **选择**：`project.yml` 为唯一真相源，`xcodegen generate` 生成工程；`.xcodeproj` 一并入库以便直接打开。
- **影响**：新增文件后必须重新 generate；改 Target 设置要改 yml 而不是 Xcode UI。

## D-003 Swift 语言模式先用 5（2026-12-04）

- **问题**：Xcode 16 默认 Swift 6 严格并发，新项目起步会产生大量隔离噪音，掩盖真实编译错误。
- **选择**：`SWIFT_VERSION = 5.0`，`SWIFT_STRICT_CONCURRENCY = minimal`；把所有跨线程入口显式标注 `@MainActor`（AppDelegate / CaptureController / CaptureSession / HotkeyCenter）。
- **影响**：P8 前评估迁移 Swift 6；当前代码已按主线程模型组织，迁移成本可控。

## D-004 静态截图用 SCScreenshotManager，按显示器像素尺寸取图（2026-12-04）

- **问题**：`CGWindowListCreateImage` / `CGDisplayCreateImage` 已被 Apple 标注废弃，macOS 15 起使用旧接口会触发系统提示。
- **选择**：`SCScreenshotManager.captureImage(contentFilter:configuration:)`（macOS 14.0+），每块显示器独立 `SCContentFilter`，`config.width/height` 取 `frame × backingScaleFactor`。
- **证据**：Apple 文档 SCScreenshotManager 可用性 macOS 14.0；WWDC23 Session 10136 说明其为静态截图的官方替代。
- **影响**：跨屏选区必须"分段采集 + 按全局坐标合成"，这一点已固化为 `CompositePlanner` 并有单测。

## D-005 覆盖层用"每显示器一个 NSWindow"，不用单一大窗口（2026-12-04）

- **问题**：跨多屏的单窗口在大尺寸下要维护一张超大位图，且窗口跨屏渲染存在不确定性。
- **选择**：每块屏一个 `SelectionOverlayWindow`，共享同一份选区模型（quartz 全局坐标），各自绘制交集。
- **影响**：跨屏拖拽依赖"事件继续投递给按下时的窗口 + 全局鼠标坐标"这一行为；已按 `NSEvent.mouseLocation` 换算，但跨屏拖拽手感需真机验证。

## D-006 全局快捷键用 KeyboardShortcuts 2.3.0（2026-12-04）

- **问题**：自研 Carbon 热键 + 录制 UI 成本高；基线 §13.1 也把该项目列为首选。
- **选择**：SPM 引入 `sindresorhus/KeyboardShortcuts` 2.3.0，MIT。
- **影响**：注册冲突无回调，热键被占用时只能表现"按下无响应"；P8 增加自检与设置页提示。许可证见 `THIRD_PARTY_NOTICES.md`。

## D-007 未实现的工具条按钮置灰而非隐藏（2026-12-04）

- **问题**：P1 阶段标注/长图/OCR/录屏/贴图尚未实现，但基线要求工具条顺序固定、动作齐全。
- **选择**：按钮照常显示、顺序不变，置灰 + 辅助功能标签 + 不响应点击。
- **影响**：用户看得到"产品全貌"，也不会误以为功能已可用；每个阶段只点亮本阶段实现的动作。

## D-008 暂不开启 App Sandbox（待 P0 矩阵书面化）

- **问题**：沙盒与否影响文件访问、屏幕捕获、贴图跨 Space 行为。
- **现状**：当前构建未启用 App Sandbox（`ENABLE_HARDENED_RUNTIME=YES`，无 sandbox entitlement）。
- **待办**：在 P3（贴图 + 任意目录保存）落地前，用真实场景验证沙盒下哪些能力受限，再形成书面结论；不得以"全局快捷键必须关沙盒"作为未经验证的理由。

## D-013 工具条图标风格对齐参考图（2026-12-04）

- **输入**：参考图用细线单色图标（空心矩形、细箭头、铅笔、棋盘格马赛克、T、图钉、下载）。
- **选择**：仍用 SF Symbols（矢量、随系统字号与深浅色自适应，比手绘 10 个图标更稳），但按参考图调整——
  - 画笔 `pencil.tip` → `pencil`（经典斜铅笔）
  - 马赛克 `square.grid.3x3` → `checkerboard.rectangle`（棋盘格，更接近参考图）
  - 长截图 `arrow.up.and.down.circle` → `arrow.up.and.down`（去外圈，回到细线感）
  - 统一 `weight = .light`、尺寸系数 0.62、按钮间距 2 → 4pt
- **不采用**：手绘矢量图标。当前功能集（长截图/OCR/录屏）与参考图不同，手绘要达到同等清晰度和多尺寸适配，成本与翻车风险都高于 SF Symbols。
- **证据**：`UI/Theme.swift`、`Toolbar/ToolbarAction.swift`、`Toolbar/CaptureToolbarPanel.swift`。

## D-012 截图界面配色对齐用户参考图（2026-12-04）

- **输入**：用户提供参考截图（蓝色选区边框、蓝色圆点锚点、深色 `W × H pt` 标签、浅色毛玻璃工具条）。
- **选择**：抽出 `UI/Theme.swift` 统一颜色与尺寸：蓝色 `#2F98F6` 边框 1.5pt、锚点直径 7pt 蓝底白环、标签深灰 92% 不透明度 + 白色等宽 11pt、工具条 `.popover` 材质 + 9pt 圆角。
- **影响**：颜色不再散落在各绘制代码里；后续样式面板、贴图选中态复用同一套常量。
- **未跟随**：工具条居中摆放（参考图是居中，本项目仍按基线放选区左下并做边界翻转）；如需改为居中，改 `ToolbarLayout` 一处即可。

## D-011 主快捷键改为 ⌥L（2026-12-04，用户决定）

- **问题**：基线默认 ⌥A；用户要求改为 `Option + L`。
- **坑**：KeyboardShortcuts 把默认值写进了 UserDefaults（`KeyboardShortcuts_looklook.capture`），只改 `default:` 不会生效，必须做一次迁移。
- **选择**：默认值改 `.l`；`HotkeyCenter.migrateLegacyShortcutIfNeeded()` 用一次性标记 `looklook.shortcutMigratedToOptionL` 覆盖旧值，之后用户在设置里自定义不会被再次覆盖。
- **证据**：`--print-shortcut` 输出 `⌥L`；`defaults read` 为 `carbonKeyCode 37 / carbonModifiers 2048`。

## D-010 每次截图必须从零开始，不复用上次选区（2026-12-04，用户决定）

- **问题**：首版按基线 §10.5 默认开启 `rememberLastSelection`，导致每次按 ⌥A 都带回上次的选区与工具条，用户认为不是"全新截图"。
- **选择**：`rememberLastSelection` 默认改为 `false`；不启用时清空已持久化的选区记录；启用时才保存。
- **影响**：覆盖基线默认值（基线 §17 明确默认值可由用户最新决定覆盖）。复用能力保留为可配置项，P8 设置页提供开关，默认关闭。
- **证据**：`looklook/Core/Settings.swift`、`looklook/Capture/CaptureSession.swift`；用户口述验收。

## D-009 覆盖层窗口层级用 .screenSaver（2026-12-04）

- **选择**：`level = .screenSaver`，`collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`。
- **状态**：全屏 App 下的实际可见性 **未验证**；若不成立，下一步尝试提升 `NSWindow.Level` 或改用 `NSPanel` 非激活面板策略。

## D-014 预览用 AppKit 直绘、导出用离屏渲染器（2026-12-04）

- **问题**：拖动时需要每帧刷新，若每帧都走 `AnnotationRenderer` 全图重渲染（2x 下 4000×2600 位图），拖动会明显卡顿。
- **选择**：分两条路径——`AnnotationPreviewDrawer` 在覆盖层坐标里用 NSBezierPath / NSAttributedString 直接画；`AnnotationRenderer` 只负责导出与复制（按像素离屏渲染）。
- **代价**：两套绘制代码，存在风格漂移风险。缓解：共用同一份 `AnnotationStyle`，几何公式（箭头头部比例、二次贝塞尔平滑、马赛克块大小）保持同一套常量；`--selftest-annotate` 会渲染样例并采样核对，漂移会在自检里暴露。
- **后续**：P6 录制标注、P7 长图预览需要离屏渲染，届时优先复用 `AnnotationRenderer`，预览只在实时拖动时走直绘。

## D-015 选择工具下的手势语义（2026-12-04）

- **问题**：同一个「选择」工具既要移动/缩放选区，又要移动/缩放/删除标注对象，二者都会响应拖拽。
- **选择**：命中顺序固定为「选中对象的锚点 → 对象本体 → 选区锚点 → 选区内部 → 空白（重开选区）」。对象锚点优先于选区锚点，避免对象贴边时抢不到。
- **双击语义**：仅当「选择工具 + 未命中对象 + 点在选区内」时，双击 = 复制并关闭（保留 P1 普通截图的肌肉记忆）；命中文字对象时双击 = 进入文字编辑，两者不冲突。
- **未做**：对象层级调整（上移/下移）、多选。基线 §4 未要求，先不加。

## D-016 文字编辑直接用原生 NSTextView（2026-12-04）

- **选择**：在覆盖层上挂无背景的 `NSTextView`，直接复用系统输入法、撤销、选区、⌘A/⌘C 等能力，不自己做文本引擎。
- **退出**：Esc / ⌘Return / 点其它位置 → 提交；提交为空则丢弃该对象（`document.discard`，不留撤销记录）。
- **风险**：中文输入法的候选窗与面板层级可能冲突，真机需验（候选窗属系统层，通常高于 `.screenSaver`）。

## D-017 缺陷记录：渲染器 2x 时漏乘缩放（2026-12-04）

- **现象**：`AnnotationRenderer.flipped()` 只做 y 翻转没乘 `scale`，导致 Retina 下矩形/马赛克/文字被画在「点」坐标上，整体偏到左上、只占 1/2 尺寸。箭头与画笔因为各自乘了 scale，看起来是对的，问题因此更隐蔽。
- **发现方式**：`--selftest-annotate` 采样像素时，矩形边框位置与马赛克区域对不上。
- **修复**：`flipped` 增加 `scale` 参数；新增回归测试 `testRectScalesWithRetinaScale`（2x 下断言 (55,55) 命中、(70,70) 落空）。
- **教训**：单测里 scale 基本都是 1，Retina 路径必须有专门的 2x 断言，否则等于没测。

## D-018 样式只影响「下一个对象」，不回改已画对象（2026-12-04，用户明确要求）

- **用户原话**：本次画了线宽 3 的矩形，之后把线宽改成 5，对刚才那个矩形不生效，下一个才生效。
- **改动**：删除 `updateStyle` 里「同步改选中同工具对象」的分支。
- **例外**：文字对象例外——选中/正在编辑的文字，其字号、字体、粗细、颜色由面板直接作用到该对象。理由：文字面板改的是这段文字本身，不是画下一段文字的默认值；不这样做则无法给已输入的文字调样式。
- **附带**：每种工具的样式只在内存里，随会话销毁，不写盘；下一次截图回到各自默认值（用户要求"下次不保留"）。本身没有持久化路径，代码层已满足。

## D-019 双击完成截图对所有工具生效（2026-12-04，用户要求）

- 之前只有「选择工具 + 选区内空白 + 双击」才复制关闭。
- 现在：任意工具、双击落在选区内 → 复制并关闭；唯一例外是双击命中文字对象 → 进入文字编辑。
- 影响：用矩形/箭头/画笔/马赛克/文字画完后，直接双击页面即可收工，不用先切回选择工具。

## D-020 滚轮调粗细/字号（2026-12-04，用户要求）

- 矩形/箭头：滚轮一档 ±1pt 线宽（1–20）；画笔 ±1pt（2–40）；文字 ±1pt 字号（8–96）；马赛克 ±0.1 强度。
- 方向约定：向上滚 = 变粗/变大。若用户实际手感相反，改一处符号即可。
- 精度：触控板用 `hasPreciseScrollingDeltas` 除以 10，避免一滑跳到底。

## D-021 箭头头部扩到 6 种（2026-12-04，参考图 5）

- `ArrowHead`：solid（实心三角）、hollow（空心三角）、thin（细线 V）、dot（圆点）、bar（T 形）、double（两端三角）。
- 样式面板用**画出形状的图标按钮**而不是文字，6 个并排；头部长度公式 `max(14pt, 线宽×6)`，比之前更长更尖，贴近参考图。
- 渲染器与覆盖层预览同步改（两处公式必须一致，`--selftest-annotate` 会输出 6 种头部的像素计数）。

## D-022 工具条视觉对齐参考图 2（2026-12-04）

- 纯白不透明底 + 1px 细边 + 8pt 圆角（原来是半透明 popover 材质）。
- 激活项改为**蓝色实底 + 白色图标**（原来是淡蓝底 + 蓝图标）。
- 高度 36→34，按钮宽度 iconSize+10，间距 4→2，图标字重 light→regular，缩放 0.62→0.60，整体更紧凑。
- 未做：参考图里的"垃圾桶"和更多图标——动作集合由基线固定，不擅自加。

## D-023 文字对象选中框与删除按钮（2026-12-04，参考图 3/4）

- 选中的标记对象右上角出现圆形「×」删除按钮（白底蓝边），点它删除；Delete 键同样可用。
- 文字对象只画四角手柄（参考图是四角），矩形/马赛克保留八点。
- 未做：参考图里的旋转手柄——需要给对象加旋转角与命中变换，属新增模型能力，先不做。
