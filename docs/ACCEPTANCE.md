# 开发验收标准（Dev Acceptance Standard）

本文件是 looklook 的**正式验收门槛**。讨论记录（`docs/DECISIONS.md`）只解释“为什么这么定”，
能不能交付以本文件为准：每条 AC 都有编号、判据、命令和证据要求，**不通过即阻断**。

---

## 0. 通用门禁（每次提交前必过）

| 门禁 | 命令 | 通过判据 | 不通过的处置 |
| --- | --- | --- | --- |
| G1 单元测试 | `xcodebuild -project looklook.xcodeproj -scheme looklook -configuration Debug -derivedDataPath build/DerivedData -destination 'platform=macOS' test` | `Executed N tests, with 0 failures` | 阻断 |
| G2 回归自检 | `python3 scripts/regression.py --evidence build/evidence` | 矩阵全 PASS，退出码 0 | 阻断；TIMEOUT 记为失败，不许改超时了事 |
| G3 隐私静态检查 | `python3 scripts/privacy_check.py` | `privacy-check: PASS` | 阻断 |
| G4 部署目标编译 | 以 `project.yml` 的 `deploymentTarget.macOS: "14.0"` 编译 Release | `BUILD SUCCEEDED` | 阻断；14 上不可用的 API 必须被 `#available` 包住，否则编译就过不去 |

规矩：G1–G4 的输出要贴在提交信息或 `build/evidence/` 里，**没有证据等于没验收**。

---

## 1. AC-CAP 截图与标注

**AC-CAP-01 八方向缩放光标**
- 判据：八个锚点各自出现对应方向光标；角点压过边（重叠时以角点为准）；拖动过程中光标方向不来回跳。
- 证据：`SelectionOverlayView.resetCursorRects` 的边→角顺序 + `--selftest-ui` 通过 + 人工 10 秒目视（8 个点各停一次）。
- 反面：只有整块一个 crosshair；或斜角用上下/左右光标冒充。

**AC-CAP-02 滚轮渐进调粗细**
- 判据：① 1→50 至少 10 格，一格不跨四成量程；② 反向立即生效，无惯性残留；③ 圆点随值变化且不触发整条面板重建；④ 文字字号按 0.5/1/2pt 分级。
- 证据：`testLineWidthProgressiveStep`、`testFontSizeProgressiveStep`、`testDotDiameterMonotonic` 全绿 + `--selftest-ui` 六张二级条图。
- 反面：八档跳、单格直达最粗、圆点滞后于实际线宽。

**AC-CAP-03 截图链路耗时**
- 判据（本机 2056×1329@2x 单屏）：`capture`（枚举+取图）≤ 300ms；`hover` 平均 ≤ 1ms；`draw` 平均 ≤ 5ms。
- 证据：`--selftest-capture-perf 20` 输出 `startup/hover/capture-perf` 三行。
- 反面：用降低 `captureResolution` 换时间、或未测就宣称“已优化”。

---

## 2. AC-OCR ⌥ 切换文字选择模式

> 2026-12-05 产品决策：废弃“OCR 默认接管鼠标、按住 ⌥ 临时让位”，改为两个互斥模式，⌥ 是**切换键不是长按键**。普通模式下 OCR 只在后台识别，绝不抢鼠标。

**AC-OCR-01 模式进入（强制项）**
- 判据：默认普通截图模式；框选后按一下 ⌥ → 进入文字选择模式；左 Option、右 Option 都要生效，且一次点按只切一次。
- 自动检查：`OptionTapDetectorTests` 4 项（单次点按切一次、重复释放不切、组合键取消、20 次点按恰好 20 次切换）。
- 人工检查：左 ⌥、右 ⌥ 各按 3 次，观察进/出模式，不出现“按一下切两次”。
- 反面：按下和释放各算一次；或按住 ⌥ 期间反复切。

**AC-OCR-02 模式内鼠标路由**
- 判据（四条同时成立）：
  1. 文字行 → 文字层接管，可拖选；
  2. 选区空白 → 不选中文字、也**不移动/缩放截图框**（本模式下截图框锁定）；
  3. 普通模式下鼠标落在文字上也不接管，框选/移框/缩放/标注完全照旧；
  4. 标注工具激活时 ⌥ 不切换；拖动/缩放过程中 ⌥ 不切换。
- 自动检查：`OCRHitPolicyTests` 5 项（行内接、空白让、普通模式不接、边缘容差、空行框）；`OCRModeSwitchTests` 4 项（工具/拖动/无选区拦截）；`--selftest-ocr-ui` 打印 `hit-test line/blank/normal`。
- 人工检查：模式内拖空白处，截图框不动；普通模式拖文字，是移框不是选字。

**AC-OCR-03 退出与恢复**
- 判据：再按一次 ⌥ 或按 Esc 都只退出文字模式，不关闭截图窗口；退出后框选/缩放/标注恢复；再次 ⌥ 立即恢复原识别结果与文字选择范围，**不重新跑 Vision**。
- Esc 分层（2026-12-05 用户选定 A 方案）：文字模式 Esc = 退模式；退回普通模式后再 Esc 才结束本次截图。不得一次 Esc 直接关窗。
- 证据：`ocrResult` + `ocrResultRect` 只按选区命中复用（代码走查）；`ocrMode` 为唯一状态源。
- 人工检查：选中一段文字 → Esc → 再 ⌥，看选中范围是否还在、是否零等待。

**AC-OCR-04 异常与区域变化**
- 判据：①识别未完成时 ⌥ → 进模式并提示“正在识别…”，完成后自动可选；②识别为空 → 明确提示“没有识别到文字”，不得静默；③选区变化后旧结果不得套用（`ocrResultRect` 比对失败即作废）。
- 证据：`autoPresentOCRIfReady` 的空结果分支 + `ocrResultRect` 比对（代码走查）。

**AC-OCR-05 右键菜单**
- 判据：仅文字模式下右键给文字层菜单，共 7 项（复制选中 / 复制全部 / 翻译 / 贴为文字 / 表格模式 / 文字列表 / 退出）；普通模式右键仍是原截图菜单。
- 证据：`--selftest-ocr-ui` 覆盖菜单构建路径 + 人工一次。

## 3. AC-TR 翻译与隐私边界

**AC-TR-01 只发选中的文字**
- 判据：翻译入参只能是 `selectedTextReflowed`；未选中文字时不得翻译，只提示“先选中要翻译的文字”。
- 证据：`scripts/privacy_check.py` 拦截 `OCRTranslator.translate(allText…)`；代码走查 `requestTranslation`。

**AC-TR-02 不联网**
- 判据：`looklook/OCR/` 下不得出现 `URLSession`、`URLRequest`、`http(s)://`；翻译只走系统 `Translation` 本地语言包。
- 证据：`privacy-check: PASS 无网络调用`。

**AC-TR-03 日志不带内容**
- 判据：日志只许出现长度、行数、布尔、语言名、耗时；不许出现选中文字、译文、整段识别文本。
- 证据：`privacy_check.py` 的 `LOG_FORBIDDEN` 规则（会拦 `\(text)` 这种变量本体，放过 `\(text.count)`）；自测能拦能放。

**AC-TR-04 浮层行为**
- 判据：显示原文 + 译文 + 「复制译文」+「关闭」；贴选区、避让屏幕边缘；失败态只给原因和一个动作，**不许给假译文**。
- 证据：`--selftest-ocr-ui` 出 `ocr-translation-panel.png`（372×190）；失败态人工一次（当时机器缺语言包，天然可测）。语言包装好之后，失败态需构造（如拔网/换未装语言对）才能复现。

**AC-TR-05 成功链路**
- 判据：语言包已装时 `--selftest-translate "<英文句子>"` 返回 `translate: … -> ok`。
- 未装包时的合格表现：返回明确语言对与下载路径，并给出「打开设置」入口。
- 证据（2026-12-05 实测，机器语言包 en↔zh 已装）：`--selftest-translate "Please open the settings window now."` → `translate: English -> Chinese chars=10 -> ok`；长句 `… lazy dog, and the settings page is ready.` → `chars=24 -> ok`；杀掉 `translationd` 冷启动后同样 3s 内成功。
- 已知坑（已修）：① 语言包刚下完或翻译服务刚重启时，`LanguageAvailability` 会短暂返回 `.supported`，界面误报“缺包”——现在 `.supported` 会等 1.5s 复查一次；② 翻译引擎冷启动可能超过 12s，看门狗由 12s 放宽到 25s；③ `translationd` 一旦在语言包安装过程中卡住，只有杀进程（`kill -9`）或重启才能恢复，超时文案已提示“重启电脑后再试”。

---

## 4. AC-OS14 降级策略

**AC-OS14-01 编译期可用性**
- 判据：部署目标 14.0，Release 编译通过即证明没有未加保护的 15+ API（`TranslationSession`/`translationTask`/`LanguageAvailability` 全部在 `@available(macOS 15.0, *)` 内）。
- 证据：G4。

**AC-OS14-02 运行期降级**
- 判据：14 上点「翻译」→ 明确提示“翻译需要 macOS 15 或更高版本”，不崩溃、不静默失败、不弹系统下载框。
- 证据：代码走查 `OCRTranslator.translate` 的 `guard #available` 在调用系统宿主之前；14 真机/虚拟机人工一次。

**AC-OS14-03 14 上其余功能不退化**
- 判据：选字、复制选中/全部、贴为文字、表格模式、文字列表在 14 上照常；新增项只是“翻译不可用”。
- 证据：G2 全矩阵在 14 上跑一遍（无 14 设备时记 TODO，不得写“已验证”）。

**AC-OS14-04 15+ 缺语言包**
- 判据：先判 `LanguageAvailability`，缺包时给路径 + 「打开设置」，**不让系统在 1×1 宿主窗口里弹下载框**。
- 证据：`--selftest-translate` 输出“还没有 English → Chinese 的语言包…”。

---

## 4.1 AC-DEPLOY 安装包可辨识

**AC-DEPLOY-01 安装包自报身份**
- 判据：`/Applications/looklook.app/Contents/MacOS/looklook --version` 须打印 `looklook <版本> (<构建号>) | 可执行路径 | built <时间>`；设置窗口标题显示同一版本号。
- 判据：`ps -Ao pid,comm` 中运行进程路径必须是 `/Applications/looklook.app/Contents/MacOS/looklook`，不得是 `build/DerivedData/...` 下的副本。
- 证据：本轮实测 `looklook 0.2.0 (2) | /Applications/looklook.app/Contents/MacOS/looklook | built 2026-12-05 11:41:24`。

**AC-DEPLOY-02 覆盖安装必须干净**
- 判据：`pkill -x looklook` → `rm -rf` 旧包 → `ditto` 新包 → `lsregister -f` 重注册 → `touch` 刷新包时间；禁止直接往运行中的实例上覆盖。
- 判据：安装后 `shasum -a 256` 的安装包可执行文件与 Release 产物一致。
- 说明：版本号必须随功能变更递增，否则用户无法区分新旧，验收结论不可复核。

---

## 4.2 AC-UI 工具条与二级条同侧

**AC-UI-01 默认都在截图框下方**
- 判据：出现二级条时，工具条与二级条同在选区下方；二级条贴在工具条下沿，不重叠、不压选区。
- 证据：`StylePanelLayoutTests`（含 `testStylePanelStaysOnSameSideAsToolbar`）。

**AC-UI-02 下方放不下则整体翻到上方**
- 判据：按「工具条高度 + 间距 + 二级条高度」预判；下方不够时，工具条与二级条**一起**到选区上方，不允许出现一个上一个下。
- 证据：`testToolbarFlipsAboveWhenStylePanelDoesNotFitBelow` + 人工把选区拖到屏幕最底部看一次。
- 反面：只看工具条高度决定翻边，结果二级条被挤出屏幕或压住选区。

---

## 4.3 AC-SET 设置页（P9）

**AC-SET-01 七个分组，无独立「工具条」页**
- 判据：侧栏恰好 7 页，顺序为 通用 / 快捷键 / 截图 / 标注 / 输出 / 录屏 / 权限与诊断；「显示选择工具」「图标大小」在标注页。
- 证据：`SettingsWindowP9Tests.testPagesAreTheSevenAgreedGroups`。

**AC-SET-02 每页都不是空壳**
- 判据：逐页 `contentHeightForTesting > 120`；不截屏（避免带上用户桌面）。
- 证据：`testEveryPageRendersContent`；`--selftest-settings` 输出各页「内容自然高度」。

**AC-SET-03 设置真实生效（有消费点才算）**
- 判据：`annotation.*` → `CaptureSession` 初始化各工具样式；`capture.afterCaptureAction` → 双击选区；`capture.saveCopyAlongside` → 复制/钉图后落盘；`recording.frameRate` → `minimumFrameInterval`；`recording.gif*` → `GIFExporter.Options`；`toolbar.*` 沿用原链路。
- 判据：工具条上的复制/保存按钮**不受** `afterCaptureAction` 影响。

**AC-SET-04 升级不丢配置**
- 判据：v5 完整配置读入后，旧值全保留、版本升 6、新字段全走默认（尤其 `arrowPreset == solidRounded`）。
- 判据：非法枚举值回落（帧率 7→30、GIF 宽 1080→720、动作 upload→copy）。
- 证据：`SettingsMigrationTests` 四个用例；`--selftest-settings` 末尾「schemaVersion=6」。

**AC-SET-05 样式与颜色/粗细独立**
- 判据：遍历四种画笔、三种杆型，color 与 lineWidth 不变；滚轮调节逻辑未被改动。
- 证据：`AnnotationStyleP9Tests`。

**AC-SET-06 预览与导出同一口径**
- 判据：宽度倍率、透明度、虚线节拍、双线间距、头部尺寸只由 `AnnotationRenderSpec` 给出；设置页缩略图直接调 `AnnotationPreviewDrawer`。
- 判据：同一对象的预览墨迹包围盒与导出墨迹包围盒一致（现有自检项 `preview vs export ink`）。
- 反面：设置页另写一套绘制；或导出侧单独写死一套常量。

**AC-SET-07 恢复默认**
- 判据：分组恢复只重置本页字段（通用页同时关掉登录项）；全部恢复回到 `AppSettings()` 并二次确认，快捷单一并回 ⌥L/⌥R。

**AC-SET-08 快捷键重复校验**
- 判据：两项填成同一组合时，后改的那项退回默认并提示占用方。
- 说明：**不做**系统级占用检测，验收里不写这条（用户 2026-12-05 决定）。

**未验证（不得写成通过）**
- 60fps 的实际掉帧率与体积：未实测，代码允许选但结论待测。
- 各设置项的人工点击验收：本轮只做了离屏渲染与单测，未在真机上逐项点。

---

## 5. 变更 → 必须重跑的门禁

| 改动范围 | 必跑 |
| --- | --- |
| OCR 交互（命中、菜单、铺层） | G1 + `--selftest-ocr-ui` + AC-OCR 人工四项 |
| 翻译与任何 `looklook/OCR/` 新代码 | G1 + G3 + `--selftest-translate` |
| 截图采集 / 覆盖层绘制 | G1 + `--selftest-capture-perf` + `--selftest-ui` |
| 设置页 / 配置字段 / 标注样式 | G1 + `--selftest-settings` + `--selftest-annotate` + `SettingsMigrationTests` |
| 任何发布前 | G1 + G2 + G3 + G4 |

---

## 6. 本轮验收记录（2026-12-05）

> 记录格式：命令 → 关键输出 → 结论。数字都来自本机实测，不做估算。

- **G1**：`Executed 174 tests, with 0 failures`（新增 `OCRHitPolicyTests` 6 项、`OCRTranslationTests` 4 项、粗细/字号/圆点 3 项、静止帧偏移 1 项）。
- **G2**：`python3 scripts/regression.py` **25 项 0 失败**（日志 `build/evidence/regression-logs/`，矩阵 `build/evidence/regression.md`）。
  首轮曾 24/25：`--selftest-scroll` 真实抓屏在静止画面报偏移 -1/+2，已按 D-106 修复后复跑转 PASS。
- **G3**：`privacy-check: PASS 无网络调用 / 日志无内容 / 翻译只传选中 / 无隐式落盘`；另跑反向自测：能拦住 `\(text)`、放过 `\(text.count)`。
- **G4**：Release `BUILD SUCCEEDED`，`deploymentTarget macOS 14.0`。
- **AC-CAP-03**：`capture=192–205ms（enum 28–32 / shot 116–121 / 调度 ~55）、overlay 19–26ms`；`hover avg 0.01ms`；`draw avg 0.12ms`。
- **AC-TR-05**：`translate: FAIL 还没有 English → Chinese 的语言包…` —— 判定为**降级路径合格、成功路径未验证**。
- **CR 修正 1（AC-OCR-02）**：按住 ⌥ 时光标原先不会变——看着能选、点了却拖框。已补 `SelectionOverlayView.flagsChanged` 重算光标区，并在 ⌥ 按下时不再给文字行铺 iBeam。
- **CR 修正 2（AC-CAP/长截图）**：静止画面两帧差 0.0000 但非逐位相等，偏移估计的「打平取大位移」把 0 判成 ±2。已加 `meanDifference < 1.5 灰阶即判静止`，并补单测 `testNearStaticFrameReportsZero`。
- **AC-DEPLOY-01/02**：`--version` → `looklook 0.2.0 (2) | /Applications/looklook.app/Contents/MacOS/looklook | built 2026-12-05 11:41:24`；运行进程 pid 9973 路径同上。安装包与 `build/DerivedData/Build/Products/Release` 可执行文件 SHA-256 一致（`d6ac4f3f…` 为换版前旧包，换版后重新比对一致）。
  期间 `strings`/`grep` 对中文串返回 0，属工具假阴性——改用 Python 按 UTF-8 字节检索，确认包内存在「先选中要翻译的文字」。**据此不得再用 `strings` 判定包的新旧。**
- **未验证项（不得写成已验证）**：① macOS 14 真机运行（只做了 14.0 编译期把关，无 14 设备）；② 翻译面板端到端 UI 点击（只验了 `--selftest-translate` 的链路，未在真实浮层里点一次）。
- **CR 修正 3（AC-OCR-02 第 4 条）**：工具条点「矩形/箭头/画笔/马赛克/文字」原先直接 `exitOCRMode()` 摘掉文字层，点回「选择」不会恢复，只能重跑识别——与「退出工具后自动恢复且不重识别」不符（键盘切工具走的是 `isTextLayerActive` 让位，两条路径行为不一致）。已改为标注工具只让位不摘层，工具切换时重算光标区，`resetCursorRects` 在文字层不活跃时不再铺 iBeam。验证：XCTest 174/174、`--selftest-ocr-ui` PASS（`hit-test line/blank/tool`）、回归 25/25；「点矩形再点选择仍可直接选字」需人工一次确认。
- **AC-OCR 改版（2026-12-05）**：验收 183 项 0 失败（新增 `OptionTapDetectorTests` 4、`OCRModeSwitchTests` 4、布局 2）；`--selftest-ocr-ui` 输出 `hit-test line=pass blank=pass normal=pass`；回归 25/25；privacy PASS。
  根因：原实现把 ⌥ 当修饰键在 `hitTest` 里实时读取，天然无法“切换”；退出 OCR 靠摘层，导致结果和选择范围一起丢。
- **AC-UI 改版（2026-12-05）**：工具条与二级条改为同侧；下方不够时整体上翻。自动覆盖 2 项，真实拖拽人工确认未做。

### P9 设置页（2026-12-05，v0.3.0）

- **G1**：`Executed 199 tests, with 0 failures`（P8 后为 183；新增 `AnnotationStyleP9Tests` 9 项、`SettingsWindowP9Tests` 4 项、`SettingsMigrationTests` 3 项）。
- **`--selftest-settings`**：PASS。窗口 720×728；七页逐页渲染并抓图，`settings-*.png` 存 `build/evidence/`；末尾「改一项 → 重读文件 → 值一致，schemaVersion=6」。
  抓图方式已从「整屏 screencapture 再裁窗」改为 `CGWindowListCreateImage(.optionIncludingWindow)`——只取本窗口，不把桌面上的其他内容拍进去。
- **`--selftest-annotate`**：PASS，含 `preview vs export ink (332,305,488,329) vs (331,305,488,329) -> ok`（预览与导出的墨迹包围盒同口径）。
- **G3**：`privacy-check: PASS 无网络调用 / 日志无内容 / 翻译只传选中 / 无隐式落盘`。
- **G4 / AC-DEPLOY**：Release 构建通过；装包后 `looklook 0.3.0 (3) | /Applications/looklook.app/Contents/MacOS/looklook | built 2026-12-05 13:08:16`；安装包与 Release 产物 SHA-256 一致（`f3e4b7bd…`）。
- **尺寸修正**：680 宽时标注页最小内容宽约 528pt，窗口会被顶到 715 并在切页时跳变；已固定 720（D-114）。
- **本轮未跑**：`scripts/regression.py` 全量 25 项（其中多项要真实抓屏，会把用户桌面拍进证据图）；60fps 实测；真机逐项点击。

### 翻译链路（2026-12-05，v0.3.0 第 5 版）

- **语言包**：用户已在「翻译语言」里装好 en↔zh（`/System/Library/AssetsV2/…SpeechTranslationAssets7` 共 867MB，`~/Library/Translation/AssetsV3/en_US-zh_CN` 符号链接齐全，`com.apple.translationd` 偏好里 `InstalledLocales = zh_CN, en_US`）。
- **卡住的真因**：`translationd` 在语言包下载过程中进入坏状态，`LanguageAvailability` 一直回 `.supported`、翻译请求发出去但永不返回。`kill -9 translationd` 后立刻恢复。
- **AC-TR-05 成功链路已实测**：`translate: English -> Chinese chars=10 -> ok`、长句 `chars=24 -> ok`；杀掉守护进程冷启动后 3s 内成功。
- **代码调整**：`.supported` 等 1.5s 复查一次（避免刚装完包误报）；看门狗 12s → 25s（冷启动十几秒）；缺包/超时文案改为提示“重启电脑”。
- **AC-DEPLOY**：`looklook 0.3.0 (5)`，built 2026-12-05 13:27:49，安装包与 Release 产物 SHA-256 一致（`974a38b2…`）。
- **仍未验证**：翻译浮层里真实点击一次（只验了命令行链路）。
