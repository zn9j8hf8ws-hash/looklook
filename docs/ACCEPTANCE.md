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

## 2. AC-OCR 默认选字

**AC-OCR-01 默认就能选字**
- 判据：框选完成后**不点任何按钮**，鼠标移到文字上直接变成文本光标并可拖选；不重复跑识别（预识别结果命中）。
- 证据：`--selftest-ocr-ui` PASS（含 `hit-test line=pass`）+ 人工一次实截。

**AC-OCR-02 ⌥ 让位（强制项）**
- 判据（四条同时成立，缺一不可）：
  1. 落在文字行 → 文字层接管，可拖选；
  2. 落在选区空白 → 穿透给框选层（拖框/调框/移选区）；
  3. **按住 ⌥ → 一律让位**，且光标从文本光标变回框选光标；
  4. 切到任何标注工具 → 文字层整体不接鼠标（且光标不再是 iBeam），切回选择工具**自动恢复、不重新识别**。
- 自动检查：`OCRHitPolicyTests` 6 项（行内接、空白让、⌥ 让、工具让、边缘容差、空行框）；`--selftest-ocr-ui` 打印 `hit-test line/blank/tool` 三个 pass。
- 人工检查：按住 ⌥ 在文字上停 2 秒，光标必须是十字；松手变回文本光标。再点「矩形」→ 点回「选择」，不点识别按钮也能直接选字。
- 反面：⌥ 在“能选”和“能拖”之间没有视觉反馈；或 ⌥ 只在 mouseDown 生效、光标仍显示 iBeam。

**AC-OCR-03 退出与抑制**
- 判据：右键「退出选字」后文字层消失，且**本次截图内不再自动出现**，直到重新框选。
- 证据：`ocrAutoSuppressed` 在 `exitOCRMode` 置位、在新建选区处复位（代码走查）+ 人工一次。

**AC-OCR-04 右键菜单**
- 判据：共 7 项（复制选中 / 复制全部 / 翻译 / 贴为文字 / 表格模式 / 文字列表 / 退出）；文字上、选区空白处都能弹出；⌥+右键仍是“结束本次操作”。
- 证据：`--selftest-ocr-ui` 覆盖菜单构建路径 + 人工一次。

---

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
- 证据：`--selftest-ocr-ui` 出 `ocr-translation-panel.png`（372×190）；失败态人工一次（当前机器缺语言包，天然可测）。

**AC-TR-05 成功链路**
- 判据：语言包已装时 `--selftest-translate "<英文句子>"` 返回 `translate: … -> ok`。
- 未装包时的合格表现：返回明确语言对与下载路径，并给出「打开设置」入口。
- 事实：本机缺 en→zh 语言包，**成功分支尚未实测**，不得在变更说明里写成“翻译已可用”。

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

## 5. 变更 → 必须重跑的门禁

| 改动范围 | 必跑 |
| --- | --- |
| OCR 交互（命中、菜单、铺层） | G1 + `--selftest-ocr-ui` + AC-OCR 人工四项 |
| 翻译与任何 `looklook/OCR/` 新代码 | G1 + G3 + `--selftest-translate` |
| 截图采集 / 覆盖层绘制 | G1 + `--selftest-capture-perf` + `--selftest-ui` |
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
- **未验证项（不得写成已验证）**：① 翻译成功链路（本机无 en→zh 语言包）；② macOS 14 真机运行（只做了 14.0 编译期把关，无 14 设备）。
- **CR 修正 3（AC-OCR-02 第 4 条）**：工具条点「矩形/箭头/画笔/马赛克/文字」原先直接 `exitOCRMode()` 摘掉文字层，点回「选择」不会恢复，只能重跑识别——与「退出工具后自动恢复且不重识别」不符（键盘切工具走的是 `isTextLayerActive` 让位，两条路径行为不一致）。已改为标注工具只让位不摘层，工具切换时重算光标区，`resetCursorRects` 在文字层不活跃时不再铺 iBeam。验证：XCTest 174/174、`--selftest-ocr-ui` PASS（`hit-test line/blank/tool`）、回归 25/25；「点矩形再点选择仍可直接选字」需人工一次确认。
