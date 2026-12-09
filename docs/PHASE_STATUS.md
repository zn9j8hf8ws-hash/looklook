# PHASE_STATUS · looklook

> 每次阶段推进都更新本文件。标记遵循手册 §12：PASS / FAIL / BLOCKED / NOT RUN / NOT APPLICABLE。

## 当前状态

| 阶段 | 状态 | 门禁结论 |
|---|---|---|
| P0 审计与技术验证 | **DONE（含 BLOCKED 项）** | 工程可构建、路线有证据、未验证项已标注 |
| P1 截图框选与工具条 | **通过（单屏）** | 用户 2026-12-04 人工验收通过；全屏 App 上层、多显示器均为 NOT RUN（见 B3 / B4） |
| P2 标注与编辑 | **通过** | 36 项单测 + 自检；真机标注、样式面板、文字输入均可用 |
| P3 钉图 | **通过** | 多钉图管理、缩放、多屏落位 |
| P4 OCR | **通过** | Vision 识别 + 复制，不留记录 |
| P5 表格识别 | **收口（用户定范围）** | 第一切片 + 跨列合并表头；纵向合并/边界拖拽不做（D-057） |
| P6 录屏 | **收口（2026-12-04 用户决定）** | 切片 1–8 全部落地；系统声音按应用过滤等列为后续增量 |
| P7 长截图 | **纵向已可用，横向/自动滚未做** | 手动纵向 + 固定栏 + 范围框 + 实时预览 + 收尾条；横向、自动滚为后续 |
| P8 设置/兼容/发布 | **切片 1、2 完成；打包待办** | 设置 7 页、登录项、配置迁移、25 项回归全通、153 单测、三份交付文档；签名/公证按用户要求暂缓 |
| P9 设置页优化 | **DONE（2026-12-05）** | 七组重排、标注样式四+四并持久化、预览/导出同口径、截图后动作、输出两档、录屏帧率与 GIF 参数、恢复默认、重复校验；199 单测；`0.3.0 (5)` 已装包 |
| 翻译链路 | **DONE（2026-12-05）** | en→zh 系统翻译实测通过；修复 `.supported` 误报与冷启动超时；`kill -9 translationd` 可解卡死 |

## P0 退出条件核对

| 条件 | 结果 |
|---|---|
| 工程现状清楚，用户文件受保护 | PASS（审计时目录为空，未覆盖任何文件） |
| 当前工程可以构建 | PASS（BUILD SUCCEEDED，warning 0） |
| 核心技术风险有证据 | PASS（见 TECH_SPIKE_REPORT） |
| 真实硬件无法验证的项目明确标记 | PASS（多显示器、全屏、授权流程均标 BLOCKED/NOT RUN） |
| 关键风险列出 P1 前置门槛 | PASS（授权、全屏层级、跨屏拖拽） |

## P1 退出条件核对（手册 §4）

| 条件 | 结果 | 证据 |
|---|---|---|
| 单屏截图、框选、工具条、双击复制稳定 | **PASS** | 用户 2026-12-04 人工验收通过 |
| 多显示器坐标有自动化测试 | PASS | ScreenGeometryTests 10 项 |
| 工具条无文字标签 | PASS（代码层） | 按钮仅图标；`ToolbarAction` 含 `.copy`（P1 之后新增，见 `ToolbarAction.swift`） |
| 复制失败不关闭内容 | PASS（代码层） | `performCopy` 失败不入 `finish()` |
| 无重复截图窗口/僵尸浮窗 | PASS（代码层） | `isRunning` + `didFinish` 双保险；真机待验 |

## P8 进度

| 切片 | 内容 | 状态 | 证据 |
|---|---|---|---|
| 1 | 设置窗口 7 页、登录项、schemaVersion 5 + 分组容错、诊断页、菜单（⌘,） | DONE（`9632dc3`，tag `p8-slice1`） | `build/evidence/settings-*.png`、`SettingsMigrationTests` 3 项 |
| 2 | 全量回归矩阵（25 项）、交付文档三份 | DONE（tag `p8-slice2`） | `build/evidence/regression.md`、`docs/archive/P8_RELEASE_REPORT.md`、`docs/USER_GUIDE.md`、`docs/KNOWN_ISSUES.md` |
| 3 | 验收修复：分段保存失败、启动失败回收、GIF 内存、文档事实错误 | DONE（tag `p8-slice3`） | `docs/archive/P8_RELEASE_REPORT.md` §9；GIF 13 秒导出峰值 523MB |
| 4 | 打包：版本号、Developer ID 签名、公证、DMG | **按用户要求暂停** | — |

回归结果：`python3 scripts/regression.py` → **25 项 0 失败**；单测 **153 项 0 失败**。详细矩阵见 `docs/archive/P8_RELEASE_REPORT.md` §2。

## 下一步

1. 用户授予屏幕录制权限 → 解除 B1/B2/B5。
2. 按 `P1_IMPLEMENTATION_REPORT.md` §6 逐条人工验收。
3. 全屏 App 覆盖层（B3）如失败，先修层级再进 P2。

## Git 检查点

- `P0+P1`：`2116618`（P0+P1: 工程骨架与截图主链路）
- 已建 tag：`p0-done`（P0 审计与骨架）、`p1-code-complete`（P1 代码完成、门禁未过；**不是** p1-done）

## 阻塞清单（需要用户或硬件）

| 编号 | 事项 | 解除方式 |
|---|---|---|
| B1 | 屏幕录制授权 | 已通过（自检 granted） |
| B3 | 全屏 App 覆盖层 | 全屏播放视频时按 ⌥A 实测 |
| B4 | 多显示器 | 外接第二块屏（最好不同缩放比） |
| B5 | 跨应用粘贴 | 双击复制后在 Pages/浏览器/微信粘贴 |
| B6 | 打包签名/公证 | 等用户决定分发方式与证书；当前 Release 构建可本机运行，不能外发 |

---

## P2 状态（2026-12-04 更新）

| 项 | 状态 | 证据 |
|---|---|---|
| 标注数据模型 + 撤销/重做 | **DONE** | `AnnotationDocumentTests` 全绿 |
| 离屏渲染器（矩形/箭头/画笔/马赛克/文字） | **DONE** | 36 项单测 + `--selftest-annotate` PASS |
| 交互（选中/移动/缩放/删除/快捷键） | **CODE COMPLETE** | 待用户真机验收 |
| 样式面板（每工具一套控件、吸附工具下方） | **CODE COMPLETE** | 待用户真机验收 |
| 文字内联编辑（中文输入法） | **CODE COMPLETE** | 待用户真机验收（重点看候选窗） |
| 标注合成进复制/保存 | **CODE COMPLETE** | `composeFinalImage()`，待粘贴验证 |
| Retina 2x 缩放缺陷 | **已修复 + 加回归测试** | DECISIONS D-017 |

**P2 未过门禁的原因**：只差人工验收（手册 §5 要求真机逐条点）。代码与自动化证据已齐，详见 `P2_IMPLEMENTATION_REPORT.md` §5 清单。

### 下一步

1. 用户按 `P2_IMPLEMENTATION_REPORT.md` §5 走一遍，反馈现象。
2. 通过后打 tag `p2-done`，进 P3（钉图）。
3. P3 开工前需先定 `PinContent` 三态抽象（图片/文字/文件），并书面确认沙盒决策 D-008。

## P2 门禁结论（2026-12-04 更新）

| 条件 | 结果 | 证据 |
|---|---|---|
| 标注绘制正确（矩形/箭头/画笔/马赛克/文字） | **PASS** | 43 项单测 + `--selftest-annotate` PASS |
| 文字测量/编辑/预览/导出一致 | **PASS** | `TextLayoutEngine` 统一排版 + 编辑器 parity 测试 + 预览/导出墨迹一致自检 |
| 滚轮调节一次一档 | **PASS** | `ScrollStepGate` 6 条单测 |
| 交互（选中/移动/缩放/旋转/删除） | **PASS** | 用户 2026-12-04 真机验收 |
| 样式面板 | **PASS** | 用户真机验收 |
| 文字内联编辑 + 中文输入 | **PASS** | 用户真机验收（候选框正常） |
| 标注合成进复制/保存 | **PASS** | 用户真机验收跨应用粘贴一致 |

**P2 = PASS**，tag `p2-done`。解锁 P3。

## P3 状态（2026-12-04）

| 项目 | 状态 | 证据 |
|---|---|---|
| PinContent / PinGeometry / PinZoomGate | **DONE** | 8 项几何与滚轮闸门测试 |
| PinWindow（无边框不激活面板、置顶、跨 Space 配置） | **CODE COMPLETE** | 跨 Space / 全屏待真机验证 |
| PinManager（多张管理、关闭、穿透、复制、重置） | **DONE** | 3 项管理器测试（五张共存、独立关闭、穿透恢复） |
| 钉图入口（工具条 / 剪贴板 / 本地文件 / 菜单） | **DONE** | 用户真机验收 |
| 缩放与透明度按档驱动 | **PASS** | 用户第二次修正后验收，4 项闸门测试 |
| 隐藏/显示钉图 | **已移除** | 用户要求（D-042） |
| `docs/archive/P3_IMPLEMENTATION_REPORT.md` | **DONE** | — |

**P3 = PASS**（2026-12-04）。跨 Space 跟随、全屏应用之上经用户真机验收通过；跨显示器因无外接屏，用户明确本轮不测，记 N/A 并入多屏阶段。`.text`/`.file` 内容视图未做，不属 §6 退出条件。tag `p3-pin-core`、`p3-code-complete`、`p3-done`。

## P4 状态（2026-12-04）

| 项目 | 状态 | 证据 |
|---|---|---|
| OCRProvider + Vision 离线识别 | **DONE** | 3 个固定样本 PASS，`docs/archive/P4_OCR_SAMPLE_RESULTS.md` |
| 语言 / 精度选项 | **DONE** | 结果窗口下拉切换，重识别 |
| 结果窗口（编辑/选中/复制/导出 TXT·MD） | **DONE** | 原生 NSTextView；待用户真机验收 |
| 失败保留原截图 | **CODE COMPLETE** | 覆盖层不关闭；待真机验证 |
| 文字钉图（双击编辑、滚轮滚动、⌘缩放、⌥透明） | **CODE COMPLETE** | `PinTextView` + 1 项单测；待真机验收 |
| 结构化元数据（JSONL） | **已废止** | D-052：不保留任何 OCR 记录，`OCRMetadataStore` 已删除 |
| 固定样本集 | **DONE** | `Tests/Fixtures/ocr` + `tools/make-ocr-fixtures.swift` |
| `docs/archive/P4_IMPLEMENTATION_REPORT.md` | **DONE** | — |

全量单测 75 项通过。**P4 = CODE COMPLETE，待真机验收**（结果窗口交互、失败保留、双击分离、文字钉图编辑）。

## P4 交互改版（2026-12-04，原图选字）

| 项目 | 状态 | 证据 |
|---|---|---|
| 取消独立结果窗口 | **DONE** | `OCRResultWindowController` 已删除 |
| 原图选字层（逐字命中/拖选/高亮/⌘C/⌘A/Esc） | **CODE COMPLETE** | 10 项选字测试 + `--selftest-ocr-ui` 渲染证据 |
| 截图内文字列表面板 | **CODE COMPLETE** | `OCRTextPanel` + 「文字列表」按钮 |
| 识别中/失败轻量提示 | **DONE** | `OCRStatusHUD`，截图不关闭 |
| 退出选字后原图与标注不变 | **CODE COMPLETE** | 选择层为叠加视图，移除即恢复；待真机确认 |
| 语言/精度切换 | **未接入新交互** | 引擎支持，缺 UI（见报告 §7） |

全量单测 84 项通过。P4 仍待真机验收（清单见 `P4_IMPLEMENTATION_REPORT.md` §8）。

## P4 追加能力（2026-12-04）

| 项目 | 状态 | 证据 |
|---|---|---|
| 复制成功反馈（鼠标旁气泡 + 可选 Tink） | **DONE** | `flashCopyFeedback`；commit `a1a525d` |
| 框选后静默后台预识别（点 OCR 零等待） | **DONE** | 真机日志：`prefetch done: 665ms` → `prefetch hit` → `ocr overlay ready` 间隔 10ms |
| 删除 OCR 落盘记录 | **DONE** | `OCRMetadataStore` 删除，旧 JSONL 已清；D-052 |
| 复制文本软换行重排 | **DONE** | `reflowedText(in:)` + 8 项单测；用户样张实测拼成单行 |

全量单测 **90 项通过**。

**P4 = DONE（2026-12-04 真机验收通过）**：复制、跨行/跨列选字、复制反馈、预识别零等待、软换行重排均实测无问题。


## P5 表格（第一切片，2026-12-04）

| 项目 | 状态 | 证据 |
|---|---|---|
| 规则表格结构推断 | **DONE** | `TableDetector`；6 项单测；rule 样本 4×3 置信度 1.00 |
| 段落/单列拒绝 | **DONE** | paragraph 样本自检 PASS |
| 截图内表格面板（改单元格、复制 TSV、切回文字） | **CODE COMPLETE** | `TablePanel` + `table-panel.png` |
| 结构化表格钉图（选格、TSV、双击编辑、缩放滚动） | **CODE COMPLETE** | `PinTableView` + `table-pin.png` |
| 跨列合并表头 | **DONE** | `TableSpan`；merged 样本 4×3、合并格落位正确；7 项表格单测 |
| 纵向合并 / 跨行文本 | **未做** | 不推断，只能人工改，见报告 §6 |
| 手工调整行列边界 | **未做** | 同上 |

全量单测 **97 项通过**。

**P5 第一切片 = 真机验收通过（2026-12-04）**：表格模式入口、预览线、面板改字、TSV、表格钉图均实测无问题。合并单元格/跨行文本/边界拖拽仍属后续增量，P5 尚未整体收口。

**P5 收口（2026-12-04 用户决定）**：用户明确「就这样吧 不改了」，表格不再追加纵向合并与边界拖拽（D-057）。P5 以「第一切片 + 跨列合并表头」为最终范围，tag `p5-slice1` 之后无新功能。

## P6 录屏（第一切片，2026-12-04）

| 项目 | 状态 | 证据 |
|---|---|---|
| 区域选择（压暗 + 拖选 + 回车/Esc） | **CODE COMPLETE** | `RecordRegionPicker`；待真机验收 |
| SCStream 采集 + H.264 MP4 写盘 | **DONE** | `--selftest-record` PASS（3.49s / 103 帧 / AVAsset 3.52s） |
| 暂停 / 继续，暂停区间压掉 | **DONE** | 墙钟 4.54s → 采集 3.49s |
| HUD（计时/暂停/停止/丢弃，可拖动） | **CODE COMPLETE** | `record-hud-frame-notexcluded.png` |
| HUD 不入镜 | **DONE** | `record-hud-frame.png` 对照图 |
| 整屏采集 + GPU 裁剪（弃用 sourceRect） | **DONE** | 抽帧落位正确；D-058 |
| 自动存 `~/Movies` + Finder 选中 | **DONE** | `--selftest-record-flow` PASS |
| 菜单入口「录制屏幕区域…」 | **CODE COMPLETE** | 待真机验收 |
| 截图工具条「录屏」按钮 | **DONE** | 点击结束截图并进录屏选区；`ToolbarActionTests` 3 项；D-064 |
| 录屏选区拖动跟手 | **DONE** | 压暗改 CALayer 合成；D-065 |
| 录制范围边框（不吃鼠标、不入镜） | **DONE** | `region-frame.png`；抽帧无红边；D-066 |
| 音频：系统声音 + 麦克风，双开关 | **DONE** | 双轨峰值 0.198 / 0.294；`record-audio.md` |
| 系统声音按应用过滤 | **未做** | 现在是整机混音 |
| 鼠标指针入镜（可关） | **DONE** | `showsCursor`，默认开 |
| 点击高亮（烧进画面） | **DONE** | 7 项单测 + `record-click-frame.png` |
| 录制中标注合成 | **DONE** | 箭头/方框；`--selftest-record-annotate` PASS；D-067/D-070 |
| 录后裁剪（预览 + 掐头去尾 + 重编码导出） | **DONE** | `--selftest-record-trim` PASS（2.7s → 裁 0.6~2.2 → 1.60s 成片）；`record-trim-flow-window.png`；D-062/063 |
| 录制期标注（箭头/方框，烧进成片、3s 淡出） | **DONE** | `--selftest-record-annotate` PASS；`hud-annotate.png`；D-067 |
| 截图选区直接当录制区域 | **DONE** | D-068；跨屏/过小才回退框选 |
| 保存裁剪可选路径 | **DONE** | NSSavePanel，默认 ~/Movies；D-068 |
| GIF 导出（ImageIO 原生，抽帧限宽） | **DONE** | `--selftest-gif` PASS（14 帧 / 360×240 / 循环 0 / 18KB）；D-072 |
| 录制快捷键 ⌥R（录制中即停止） | **DONE** | 日志 `hotkey registered: ⌥L record=⌥R`；`RecordHotkeyTests` 4 项；D-071 |

全量单测 **129 项通过**。

**P6 收口（2026-12-04 用户决定「P6 就算完结了」）**：切片 1–8 为最终范围，tag `p6-done`。真机验收不再单独走流程，后续发现具体问题按 bug 修；明确不做的项见 `P6_IMPLEMENTATION_REPORT.md` §5（系统声音按应用过滤、录制中操作被录应用、文字标注、逐帧裁剪）。

## P7 长截图（切片 1，2026-12-04）

拼接改用 MIT 的 ScrollSnap 移植（估算器 + 增量画布），自研拼接器已删；来源见 `THIRD_PARTY.md`，决策见 D-074。

| 项目 | 状态 | 证据 |
|---|---|---|
| 手动纵向长截图（选区视口 + 定时抓帧 + 拼接 + 存 PNG） | **CODE COMPLETE** | `--selftest-scroll` PASS：偏移 300/360/490/350 全对（置信 1.00），整图与 ground truth 差 0.0000，接缝 0.0000 |
| 真实抓屏裁剪（Retina 换算） | **DONE** | 600×400 点 → 1200×800 像素；`scroll-real-crop.png` |
| 固定表头/底栏不带偏偏移 | **DONE** | 90px 固定表头下真实滚动 420 识别为 420 |
| 静止画面不攒帧 / 不自动结束 | **DONE** | 静止两帧偏移 0；只有点「完成」才收尾 |
| 增量合成（内存 O(结果)、回滚不缩） | **DONE** | `testCanvasMatchesGroundTruth`、`testBacktrackKeepsCapturedExtent` |
| 工具条「长截图」入口 | **CODE COMPLETE** | 白名单已开；待真机验收 |
| 采集期范围框（不遮挡、事件穿透、不入图） | **DONE** | `--selftest-scroll-viewport` PASS：显示/隐藏框抓图平均差 0.0000；`scroll-viewport.png`；D-075 |
| 完成后保存 + 复制到剪贴板 | **DONE** | PNG + TIFF 双写；D-075 |
| 实时预览 / 接缝纠错 | 未做 | 切片 2 |
| 固定底栏只出现一次（静态边带检测） | **DONE** | `testStickyFooterDoesNotRepeat`；`--selftest-scroll` 底栏段 90px / 640×1370 / 差 0.0000；D-076 |
| 固定表头不带走偏移（先切边带再估偏移） | **DONE** | `testTallStickyHeaderDoesNotBiasOffset`；`--selftest-scroll` 表头段 90px 表头 / 640×2300 / 顶栏下方差 0.0000；D-077 |
| 横向长截图 | 未做 | 切片 4 |
| 自动滚动 | 未做 | 切片 5 |
| 超长分块导出 | **DONE** | 20000px 一段逐段写盘（D-081、D-083） |

全量单测 **150 项通过**（接缝纠错 D-082、超长流式 D-083，tag `p7-slice10`）。

**P7 收口（2026-12-04 用户决定「横向长截图不用做了、自动滚动也不要了」）**：P7 范围到此为止，tag `p7-done`。已交付：手动纵向长截图（视口 + 定时抓帧 + 移植拼接）、固定表头/底栏、范围框与实时预览、接缝纠错、条带画布 + 超长流式写盘。明确不做：横向长截图、自动滚动（CGEvent 投递在本机不可靠）。tag `p7-slice1` 是自研版，移植改造见 `p7-slice2`。

**P7 还没做的（横向/自动滚之外）**：

| 项 | 状态 | 说明 |
|---|---|---|
| 实时预览 + 进度 + 认不出提示 | **DONE** | `ScrollCapturePreview`；D-079 |
| 卡顿修复（每帧 2.5s → Release 下毫秒级） | **DONE** | 降采样 + Vision 兜底 + 扁平数组；D-080 |
| 接缝纠错（拼错时手动上/下微调一格） | **DONE** | `LongShotSeamEditor` 1:1 loupe + 红虚线；`--selftest-scroll-seam` PASS 差 0.0000（丢行精确、还原无损）；只能减不能补；D-082 |
| 横向长截图 | 未做 | 切片 4 |
| 自动滚动（按住连滚 / 定时滚） | 未做 | 切片 5 |
| 超长分块导出 | **DONE** | 单张限 20000px，超过分段写 `-1`/`-2`；剪贴板给第一段；`LongShotChunkTests` 2 项 |
| 长图输出改成条带存储（O(n)） | **DONE** | `ScrollCanvas` 条带 + 按需合成；D-081 |
| 性能自检（真机尺寸每帧耗时） | **DONE** | `--selftest-scroll-perf`：Release 48.5ms/帧、合成 8900px 10ms |
| 真超长（>24000px）流式写盘 | **DONE** | 条带超预算落盘 + 按需读回；`--selftest-scroll-long` PASS（45212px，3 段差 0.0000，内存 16MB vs 全内存 70MB）；D-083 |


## P8 设置 / 兼容 / 发布（切片 1，2026-12-04）

| 项目 | 状态 | 证据 |
|---|---|---|
| 设置窗口（左侧分组导航 + 右侧内容页） | **DONE** | 7 页：通用/快捷键/截图/工具条/输出/录屏/权限与诊断；`settings-通用.png`、`settings-快捷键.png`、`settings-输出.png`、`settings-权限与诊断.png`；D-084 |
| 设置项覆盖（工具条/截图/输出/录屏/钉图/长图/OCR） | **部分** | 已有消费点的项全部上架；标注/OCR/钉图/长图目前无独立配置项，不造空开关 |
| schemaVersion + 迁移 + 损坏备份 + 原子写 | **DONE** | v3 老配置补默认值不丢改动；坏文件备份成 `corrupt-*.json`；`SettingsMigrationTests` 3 项；D-084 |
| 普通开关即时保存 / 文本防抖 | **DONE** | 文本 400ms 防抖；`SettingsStore.update` 发 `.looklookSettingsChanged` 同步菜单勾选 |
| 开机启动 | **DONE（受签名限制）** | `SMAppService.mainApp`；未安装到 /Applications 时如实报错并回弹开关 |
| 快捷键冲突提示 | **DONE（间接）** | 诊断页 5 秒自检看 `lastCaptureAt`；系统库不回报注册失败，无法在注册时直接判定 |
| 权限状态与跳转 | **DONE** | 屏幕录制/辅助功能/麦克风真实状态 + 直达系统设置 |
| 全量回归矩阵（25 项 `--selftest-*`） | **DONE** | `scripts/regression.py` → 25 项 0 失败；`build/evidence/regression.md` + 逐条日志 |
| 用户手册 / 已知问题 / 发布报告 | **DONE** | `docs/USER_GUIDE.md`、`docs/KNOWN_ISSUES.md`、`docs/archive/P8_RELEASE_REPORT.md` |
| 许可证清单 | **DONE** | `docs/THIRD_PARTY.md`（ScrollSnap MIT / screen-capture-macos Apache-2.0 / KeyboardShortcuts MIT；GPL 仅读思路） |
| 发布包（签名/公证/DMG） | **暂停（用户要求）** | 见 B6；Release 构建本机可运行，不能外发 |
| 多显示器 / 全屏 / 多 Space / 跨应用粘贴 | **NOT RUN** | 无设备或需人工，已在 `KNOWN_ISSUES.md` 单列 |

全量单测 **153 项通过**（tag `p8-slice1`）；回归矩阵 **25 项 0 失败**（tag `p8-slice2`）。
