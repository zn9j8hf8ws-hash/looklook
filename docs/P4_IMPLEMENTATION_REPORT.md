# P4 实现报告：OCR 与文字贴图

对应手册 `EXECUTION_HANDBOOK.md` §7。日期 2026-12-04。

## 1. 交付能力

| 能力 | 实现 | 状态 |
|---|---|---|
| OCR 引擎 | `OCRProvider` 协议 + `VisionOCRProvider`（Apple Vision，离线） | 已完成 |
| 入口 | 截图工具条「文字识别」按钮（原置灰项启用） | 已完成 |
| 识别对象 | 当前选区 + 全部标注合成后的最终图（`composeFinalImage()`），原图与标注状态不被修改 | 已完成 |
| 语言 | `zh-Hans / zh-Hant / en-US`，结果窗口可切「中英混排 / 仅中文 / 仅英文」 | 已完成 |
| 精度 | `.accurate` / `.fast`，结果窗口可切「精确 / 快速」 | 已完成 |
| `minimumTextHeight` | 按图像高度**比例**传递（0 = 用 Vision 默认），不再出现"传 8 一个都识别不出" | 已完成 |
| 结果窗口 | 独立 `NSWindow` + 原生 `NSTextView`：可划选、选词、输入法、编辑 | 已完成 |
| 复制 | 复制全文 / 复制选中 | 已完成 |
| 导出 | TXT / Markdown（`NSSavePanel`） | 已完成 |
| 失败处理 | 抛 `OCRError.noText` 或带原因的失败，覆盖层不关闭、原截图保留、可重试 | 已完成 |
| 重新识别 | 结果窗口内对同一张图重跑（可先调语言/精度） | 已完成 |
| 文字贴图 | 结果窗口「贴为文字」：有选区贴选区，否则贴全文 | 已完成 |
| 文字贴图编辑 | 双击进入 `NSTextView` 编辑，Esc / ⌘Return 提交，Enter 换行 | 已完成 |
| 文字贴图滚轮 | 普通滚轮滚内容，⌘+滚轮缩放（改字号），⌥+滚轮调透明度 | 已完成 |
| 结构化元数据 | JSONL 落盘 `~/Library/Application Support/looklook/ocr/records-YYYYMMDD.jsonl` | 已完成 |
| 固定样本集 | `Tests/Fixtures/ocr/{zh,en,mixed}.png` + 生成脚本 `tools/make-ocr-fixtures.swift` | 已完成 |
| 识别结果记录 | `docs/P4_OCR_SAMPLE_RESULTS.md`（`--selftest-ocr` 生成） | 已完成 |

## 2. 架构

```
OCR/
├── OCRProvider.swift           OCRLine / OCRResult / OCROptions / OCRError / OCRProvider 协议
├── VisionOCRProvider.swift     VNRecognizeTextRequest，后台队列执行，行按“上→下、左→右”排序
├── OCRMetadataStore.swift      JSONL 记录：文本、逐行框、语言、耗时、原图 SHA256 指纹
└── OCRResultWindowController.swift  结果窗口（文本编辑、复制、导出、重识别、贴为文字）

Pin/
└── PinTextView.swift           文字贴图的绘制/滚动/编辑，排版走 TextLayoutEngine
```

关键决定：

- **文字不烧成位图**（`PinContent.text` 保留字符串 + 样式），排版复用标注那套 `TextLayoutEngine`，所以同一个字号在标注、OCR 窗口、贴图上看起来一致。
- **文字贴图缩放改字号**而不是拉伸窗口，避免放大后糊成一团；窗口尺寸随排版结果重算。
- **结果窗口是独立窗口**，它的双击只做选词，不会落到截图覆盖层的"双击复制关闭"逻辑上；OCR 成功后会话已 `finish()`，覆盖层已销毁，双重保险。

## 3. 自动化证据

- 全量 **75 项**单测通过（P3 时为 67，P4 新增 8 项）。
- `OCRTests`（7）：中文样本、英文样本、中英混排样本识别关键词命中；行序自上而下；空白图必须抛 `noText`；原图指纹稳定且可区分；`OCRRecord` 可完整编解码。
- `PinTests`（12，新增 1）：文字贴图内容必须是 `.text`、缩放按字号生效且窗口变宽。
- `--selftest-ocr` 实测（固定样本，484ms / 113ms / 115ms，全部 PASS）：

```
zh    → 文字识别测试 / 第二行中文内容
en    → Hello LookLook / OCR 2026
mixed → 订单号 2026-1204 / Total ¥128.00
```

（完整输出见 `docs/P4_OCR_SAMPLE_RESULTS.md`）

## 4. 待用户真机验收

1. ⌥L 框选一段界面文字（中文、英文、混排各一次）→ 点工具条「文字识别」→ 结果窗口文本是否正确。
2. 结果窗口里划选、⌘C、输入法输入、⌘Z 撤销是否正常。
3. 复制全文 / 复制选中粘贴到别的应用是否一致。
4. 导出 TXT 与 Markdown 是否落盘、编码正确。
5. 把语言切到「仅英文」再识别中文，确认失败提示合理且**原截图还在**（覆盖层不消失）。
6. 「贴为文字」生成文字贴图，双击能编辑、Esc 结束、⌘+滚轮能放大、普通滚轮能滚长文本。
7. 双击结果窗口的文本区，确认不会触发截图那边的"双击复制关闭"。

## 5. 已知限制

- 手写体、艺术字、竖排中文识别率明显低于印刷体（Vision 的能力边界，不是实现问题）。
- 段落结构是按行框纵向间距归并的启发式结果，纯文本控件里编辑后不再重算位置。
- 元数据里的原文与逐行框会写在本机 JSONL；日志里只记行数与耗时，不记文本（基线 §11.2）。
- 结果窗口目前单例，重复识别会覆盖同一个窗口内容；多结果对比留到需要时再做。

## 6. 结论

代码完成，自动化证据齐。**P4 尚未门禁**：需用户按 §4 真机逐条验证（尤其第 5、7 条，涉及失败保留与双击分离）。
