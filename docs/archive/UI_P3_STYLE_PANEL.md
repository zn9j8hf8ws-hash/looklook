# P3 样式面板改造报告（2026-12-04）

## 1. 结论先说

样式面板按 D-090 / D-094 改完：高度 40→**64pt**、字号 10→**11**、颜色区改「主行 8 色 + 更多」、白底改语义底 + 发丝边，20 色值与顺序一个没动。

代码提交见第 6 节。

## 2. 改了什么

| 文件 | 改动 |
|---|---|
| `looklook/Toolbar/StylePanel.swift` | 背景改 `NSVisualEffectView(.hudWindow, .behindWindow)` + `Palette.background` 70% 罩层 + 共用发丝边；内边距 5/6→10、组间距 5→8；粗细块 30→44；色块井 30→34；色板区改主行 8 色（24pt）+「更多」按钮；字号 10→11；箭头分段容器白底→语义色；新增 `MoreColorsGridView`（20 色原顺序两行十列）与 `showMoreColors`（NSPopover） |
| `looklook/UI/HairlineBorder.swift`（新） | 双色发丝边从工具条抽成共用组件，工具条与面板同一条边 |
| `looklook/Toolbar/CaptureToolbarPanel.swift` | 删除私有 `BorderOverlay`，改用 `HairlineBorder`（纯搬家，无行为变化） |
| `looklook/App/UISelfTest.swift` | 新增 `style-more-colors.png` 输出（更多面板的离屏证据） |
| `Tests/StylePanelPaletteTests.swift`（新） | 3 项保险丝：20 色值冻结、主行 8 色冻结、主行保持原相对顺序 |

没动的：颜色值与顺序、面板横向布局、滚轮调粗细、色块井取色器、B/I/字体/对齐的行为、`StylePanelLayout` 落位（P2 已改）、工具条。

## 3. 三个实测出来的坑

1. **64pt 不是白来的**：`NSStackView.fittingSize` 在「内容 44 + 上下内边距 20」时只报 54（内边距只算了一遍）。高度改成「最高子视图 + 上下内边距」明算，五种工具的面板现在都是实打实的 64。
2. **选中环被 layer border 吃掉**：间隙环先用 `layer.borderColor` 画，CALayer 的 border 盖在自绘内容之上，环只剩四个角。改成强调环 + 间隙环全部在 `draw` 里自绘后正常。
3. **字体弹框竖排是旧账**：自检图里字体弹框标题竖排，在改前证据（`ui-before/*/style-text.png`）里一模一样——离屏渲染 NSPopUpButton 的假象，不是 P3 回归，真机不受影响。记在此处，不再追。

## 4. 测试结果

- XCTest：**161 项 0 失败**（158 + 3 项色板保险丝）
- 回归脚本：**25 项 0 失败**
- `--selftest-ui`：五种工具面板全部 **64pt**（rect 425 / arrow 464 / pen 372 / mosaic 452 / text 588），更多面板 272×64，PASS
- `--selftest-toolbar-occlusion`（新面板尺寸下复跑）：**PASS**，面板/工具条都不压 200×200 选区
- 包体：仍 **1.8MB**

## 5. 证据图

| 图 | 路径 |
|---|---|
| 画笔面板 改前/改后（浅） | `build/evidence/ui-p3/compare-style-pen-light.png` |
| 画笔面板 改前/改后（深） | `build/evidence/ui-p3/compare-style-pen-dark.png` |
| 文字面板 改前/改后（浅） | `build/evidence/ui-p3/compare-style-text-light.png` |
| 文字面板 改前/改后（深） | `build/evidence/ui-p3/compare-style-text-dark.png` |
| 更多面板（20 色全量） | `build/evidence/ui-p3/dark/style-more-colors.png`、`light/style-more-colors.png` |
| 200×200 遮挡复验 | `build/evidence/ui-p3/occlusion-200.png` |

## 6. 提交

- 代码：见 `git log`（本阶段一次提交，前缀 `ui-p3-`）
- 文档：D-094 入 `DECISIONS.md`；`UI_DESIGN_SYSTEM.md` §6 样式面板标记完成、§7 补 D-094 两行

## 7. 未决与下一步

- 主行 8 色的选择（黑红橙黄绿蓝紫白）是我的默认方案，依据是「高饱和 + 黑白锚点」；你要是想换哪 8 个，改 `StylePanel.primarySwatchIndexes` 一行即可，保险丝测试会跟着提醒你同步。
- 下一步 P4：OCR 覆盖层与表格面板的视觉迁移（OCR 功能冻结，只修视觉缺陷）。
