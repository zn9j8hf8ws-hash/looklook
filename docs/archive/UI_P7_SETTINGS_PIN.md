# P7 设置页与钉图视觉迁移报告（2026-12-04）

## 1. 结论先说

设置页从"整页平铺 20 个控件"改成"侧栏 + 卡片分组"，并把"挤"这个实际问题按三层拆开解决：块间距（28）、行内上下留白（16）、文字行距（3）。钉图加了双色描边，让钉图在任意背景上都有边。

## 2. 设置页

| 项 | 改前 | 改后 |
|---|---|---|
| 窗口 | 780×560 | **680×690** |
| 侧栏 | 160 宽、纯文字 | 160 宽、16pt SF Symbol + 8pt 间距 + 分组标题 |
| 内容 | 平铺控件，靠空白分隔 | `SettingsCardView`（`Palette.elevated` + `Palette.border` 发丝边 + 圆角）分组，组内 `SeparatorLine` 分行 |
| 块距 | 10 | 28 |
| 行内留白 | 0（`NSStackView.edgeInsets`） | 每行套一层 wrapper，上下各 16 |
| 说明文字行距 | 0 | 3pt，且改用自绘 `SettingsInfoLabel` |
| 宽控件 | 挤在同一行 | `wideRow()`：文字在上、控件另起一行 |

**关键坑（P3 已踩过一次，这次又踩）**：`NSStackView.edgeInsets` 不参与固有高度计算，把 padding 设在它上面，视觉上等于没加——分隔线会紧贴文字。改成外层容器约束 top/bottom 16 后，行高才真正涨起来。

**第二个坑**：`NSTextField` 配 `NSParagraphStyle.lineSpacing` 在自动布局里算不准高度，多行会被裁掉最后一行（实测"失败。"第二行消失）。改用自绘 `SettingsInfoLabel`（`boundingRect` 自己量高）后稳定。

## 3. 钉图

`looklook/Pin/PinBorderOverlay.swift`（新）：黑 28% 外圈 + 白 26% 内圈，`hitTest` 返回 `nil`，不吃点击、不影响拖动。`PinWindow` 在 `contentView` 上叠一层。

## 4. 一次回退（记在这里避免重犯）

曾给 `Annotate/TextMetrics.paragraph` 全局加 `lineHeightMultiple = 1.15`，`--selftest-annotate` 立刻报 `text ink origin=332,310 box=330,300 -> fail`——标注框内墨迹整体下移约 10pt。**已回退**，全局行距保持 1.0（D-098），行距只在设置页局部加。

## 5. 测试与证据

- 回归 25 项 0 失败（含 `--selftest-settings`、`--selftest-pin`、`--selftest-annotate`）。
- 证据：`build/evidence/ui-p7/{dark,light}/settings-{通用,快捷键,截图,工具条,输出,录屏,权限与诊断}.png`（各 7 页）、`pin-{image,table,text}.png`、`compare-settings.png`、`compare-pin-text.png`。
