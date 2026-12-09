# P4 OCR / 表格视觉迁移报告（2026-12-04）

## 1. 结论先说

OCR 与表格只换皮：写死的白底/系统边换成语义底 + 发丝边，字号上令牌，表格去掉双层边框。**字符选择、复制、识别、编辑逻辑一行没动**，也没加任何信息条（D-091 冻结项）。

代码提交见第 6 节。

## 2. 改了什么

| 文件 | 改动 |
|---|---|
| `looklook/OCR/OCROverlayView.swift` | 悬停/选中高亮 `Theme.selectionBlue` → `Palette.accent`（透明度 0.14 / 0.32 / 0.75 不变） |
| `looklook/OCR/OCRTextPanel.swift` | 面板底 `windowBackgroundColor 0.97` → `Palette.elevated` + `HairlineBorder` + `Radius.panel`；标题 12 medium → 13 semibold；正文 13 → 令牌 body；内边距 8；文本区与滚动区透明；状态 HUD 黑底 0.72→0.78、字号走 caption |
| `looklook/Table/TablePanel.swift` | 分隔线 `systemBlue 35%` → `accent 42%`；面板同上换底换边；去 `bezelBorder`；行高 22→24；标题/警告/单元格字号上令牌 |
| `looklook/App/OCRSelfTest.swift` | 新增离屏证据：`ocr-text-panel.png`、`ocr-status-hud.png`（仅测试代码） |

没动的：`OCRSelectionModel`、`OCRProvider`、`VisionOCRProvider`、`TableModel`/`TableDetector`、面板按钮集合、右键菜单、快捷键、复制与折行逻辑。

## 3. 视觉上的判断（含一处"看起来没变"）

- OCR 高亮换成 `Palette.accent` 后，肉眼几乎看不出差别——`accent` 与原 `selectionBlue` 只差几个色阶。这是刻意接受的：OCR 功能冻结，本轮价值在于把写死的颜色收进令牌、把深色下"两种灰拼在一起"的问题消掉，不是换个新皮肤。
- 表格原来 `bezelBorder` + 自己画的圆角边 = 双层边，深色下尤其脏；去掉 bezel 后干净了。
- 文本区/滚动区原来各自带 `windowBackgroundColor`，在语义底上叠出第二层灰；改成透明后深浅色都只剩一层。

## 4. 测试结果

- XCTest：**161 项 0 失败**
- 回归脚本：**25 项 0 失败**（含 `--selftest-ocr-ui`、`--selftest-table`）
- `--selftest-ocr-ui`：深浅两套均 PASS，覆盖层 4 张 + 文字面板 + 状态 HUD
- `--selftest-table`：rule / merged / paragraph 三段全 PASS
- 包体：仍 **1.8MB**

## 5. 证据图

| 图 | 路径 |
|---|---|
| 表格面板 改前/改后（浅） | `build/evidence/ui-p4/compare-table-panel-light.png` |
| 表格面板 改前/改后（深） | `build/evidence/ui-p4/compare-table-panel-dark.png` |
| OCR 文字面板（浅 / 深） | `build/evidence/ui-p4/{light,dark}/ocr-text-panel.png` |
| OCR 状态 HUD（浅 / 深） | `build/evidence/ui-p4/{light,dark}/ocr-status-hud.png` |
| 覆盖层 全选 / 部分选（zh、mixed） | `build/evidence/ui-p4/{light,dark}/ocr-overlay-*.png` |
| 表格面板（深浅）与叠加层 | `build/evidence/ui-p4/{light,dark}/table-panel.png`、`table-overlay*.png` |

## 6. 提交

- 代码 + 文档：本阶段一次提交，前缀 `ui-p4-`；D-095 已入 `DECISIONS.md`，`UI_DESIGN_SYSTEM.md` §6/§7 已同步。

## 7. 已知限制

- 文字列表 chip（`OCRListChip`）只有字号令牌化。它是系统 bezel 按钮，离屏 `cacheDisplay` 不画标题（只出一个空框），截了是误导证据，所以本轮没出图，也没为出图去改组件。
- 表格面板行数少时下方空白较大（520×360 固定尺寸，改前就如此）。要不要随内容收缩，属于布局取舍，等你定，不擅自改。

## 8. 下一步

P5：录屏 HUD（计时 17pt 等宽、按钮圆形图标、麦克风状态）与长截图 HUD / 收尾条的尺寸统一。这两块会动到手感，改完要真机录一段确认。
