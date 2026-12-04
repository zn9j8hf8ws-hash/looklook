# UI 设计系统（P1）

落地文件：`looklook/UI/Theme.swift`（在旧常量之后新增 `Theme.Palette / Typography / Spacing / Radius / State`）
对照板：`--selftest-theme`，输出 `theme-sheet.png`，浅色/深色各一张
证据：`build/evidence/ui-p1/{light,dark}/theme-sheet.png`

**本阶段只建立令牌，没有迁移任何控件**，因此界面外观与 P0 截图逐像素一致。迁移从 P2 开始，每个阶段只改一个组件族。

---

## 1. 颜色

所有颜色都是动态色（`NSColor(name:dynamicProvider:)`），浅色与深色各自取值，不靠反色。

| 令牌 | 用途 | 浅色 | 深色 |
|---|---|---|---|
| `Palette.accent` | 选区边框、激活项、主按钮 | #2F98F6 | #3EA3FB（略提亮，避免深底发闷） |
| `Palette.accentSoft` | 激活背景、选中行 | 蓝 14% | 蓝 22% |
| `Palette.background` | 窗口底 | `windowBackgroundColor` | 同左 |
| `Palette.surface` | 卡片、面板内部 | `controlBackgroundColor`（#FFF） | #3F3F41（D-099：深色下**不再**用系统值，见下注） |
| `Palette.elevated` | 浮层/HUD/工具条降级底 | 近白 96% | #474749 96%（D-099） |
| `Palette.textPrimary` | 主文字 | `labelColor` | 同左 |
| `Palette.textSecondary` | 说明文字 | `secondaryLabelColor` | 同左 |
| `Palette.textTertiary` | 占位、时间戳 | `tertiaryLabelColor` | 同左 |
| `Palette.textOnDark` | 深色/彩色底上的文字 | 白 | 白 |
| `Palette.textOnDarkSecondary` | 深色底次级文字 | 白 68% | 白 68% |
| `Palette.separator` | 分隔线 | `separatorColor` | 同左 |
| `Palette.border` | 浮层/控件边框 | 黑 12% | 白 14% |
| `Palette.borderSubtle` | 卡片内部分隔 | 黑 6% | 白 8% |
| `Palette.success / warning / error` | 状态 | systemGreen / Orange / Red | 同左 |
| `Palette.disabledText` | 禁用文字 | `tertiaryLabelColor` | 同左 |

深色三层（D-099，2026-12-04 实测）：窗口底 #3B3837（含 vibrancy 合成）→ `surface` #3F3F41 → `elevated` #474749。
`controlBackgroundColor` 在深色下是 #1E1E1E，比窗口底还暗（卡片会"凹"），因此深色下不再用它；
浅色仍用系统值，未做改动。

硬规则：

1. 不再出现 `NSColor.white` / `NSColor.black` 直接当作背景或文字色（选区标签这种"永远深底白字"的例外走 `textOnDark`）。
2. 边框必须用 `Palette.border`，不要在深色下继续用黑色——深色底上黑边等于没有边。
3. 成功/警告/错误只用于状态，不用于装饰。

## 2. 字体

统一 SF 系统字体，五个层级，不再出现 10pt 正文。

| 令牌 | 字号/字重 | 用途 |
|---|---|---|
| `Typography.title` | 15 semibold | 设置页标题 |
| `Typography.section` | 13 semibold | 分组标题、面板标题 |
| `Typography.body` | 13 regular | 正文、设置行、表格单元格 |
| `Typography.caption` | 11 regular | 说明文字、辅助信息 |
| `Typography.timer` | 17 semibold，等宽数字 | 录屏计时 |
| `Typography.badge` | 11 medium | 状态胶囊 |

## 3. 间距与圆角

- 间距只用 `Spacing.xs(4) / s(8) / m(12) / l(16) / xl(20) / xxl(24)`。
- 圆角三档：`Radius.control(6)` 小控件、`Radius.toolbar(10)` 浮动工具条、`Radius.panel(10)` 面板/卡片/HUD。
- 旧的 4/5/6/8/9 混用值在迁移时逐步收敛，迁移完成的组件不再出现裸数字。

## 4. 状态与阴影

| 令牌 | 值 | 说明 |
|---|---|---|
| `State.hoverFillAlpha` | 0.08 | 悬停填充，叠加在当前底色上 |
| `State.pressedFillAlpha` | 0.14 | 按下填充 |
| `State.disabledAlpha` | 0.35 | 禁用（比现在的 0.28 略高，深色下才看得见） |
| `State.shadowOpacity / Radius / Offset` | 0.18 / 12 / (0, -2) | 浮层统一阴影 |

## 5. 材质与降级方案（P2 已实测定案，见 D-092）

工具条定案参数：

- `material = .hudWindow`，`blendingMode = .behindWindow`，`state = .active`
- 叠一层 `Palette.background` **70%** 罩层（白底上单靠 `.hudWindow` 会糊成中灰，白图标只有 2.4:1）
- 边框用**双色发丝边**：外侧黑 38% + 内侧白 30%（单一颜色的 1px 边在饱和底色上必有一侧失守）
- 激活态白图标压 `Palette.accentFill`（深一档的强调色，实测 3.8:1；原来的 `accent` 只有 2.68:1）
- 阴影走 `State` 那套

实测结果（`--selftest-toolbar-contrast`，真屏抓图 + 逐按钮采样，明细在 `build/evidence/ui-p2/toolbar-contrast.md`）：

| 材质 | 白底 图标 / 边界 | 黑底 图标 / 边界 | 彩色底 图标 / 边界 |
|---|---|---|---|
| **hudWindow（定案）** | 3.79 / 9.29 | 3.79 / 3.95 | **3.79 / 3.61** |
| popover | 3.79 / 10.80 | 3.79 / 4.01 | 3.79 / 3.84 |
| elevated（实心底，降级） | 3.79 / 12.73 | 3.79 / 3.78 | 3.79 / 4.17 |

判据仍按内容分开，不套同一个阈值：

| 内容 | 最低对比度 | 采样对象 |
|---|---|---|
| 普通尺寸文字（≥ 13pt） | **4.5:1** | 文字笔画与底色 |
| 大号文字（计时 17pt semibold） | 3:1 | 同上，仅作下限 |
| 图标、控件边界、分隔线、状态点 | **3:1** | 图标描边与底色 |

降级顺序：`.hudWindow → .popover → Palette.elevated` 实心底（降级不影响布局与交互）。改材质必须重跑一次自检，不接受"看着还行"。

## 6. 组件迁移映射（P2 起逐项执行）

| 组件 | 迁移内容 | 风险 |
|---|---|---|
| 主工具条 | 高度 40→44、符号 16.8→15pt（`iconSize × 15/28`）、按钮 40×36→32×28、分组间距 1→8、加悬停/按下/激活/禁用、毛玻璃底 | 定位/翻转/吸附需同步回归——**P2 已完成** |
| 样式面板 | 40→64pt、字号 10→11、色板常用 8 + 更多（D-094）、白底改语义底+发丝边（落位在 P2 已避开选区，D-093） | 遮挡面积增加；滚轮调参不回归——**P3 已完成** |
| 录屏 HUD | 计时→17pt 等宽、按钮改圆形图标、加麦克风状态 | 不改按钮位置与行为——**P5 已完成**（D-096） |
| 长截图 HUD / 收尾条 | 统一 44 高单行、尺寸同族 | 不改采集流程——**P5 已完成**（D-096） |
| 裁剪窗口 | 双把手时间轴、按钮分主次 | 不改裁剪计算——**P6 已完成**（D-097） |
| 设置 | 限宽 680、卡片分组、侧栏图标、行内 16pt 留白 | 7 页全量回归——**P7 已完成**（D-098） |
| OCR 覆盖层 / 文字面板 / 状态 HUD | 高亮走 `Palette.accent`；面板语义底 + 发丝边；标题 13 semibold、正文 13、辅助 11 | OCR 功能冻结，只换皮——**P4 已完成** |
| 表格叠加层 / 表格面板 | 分隔线 `Palette.accent` 42%；面板去 bezel、语义底 + 发丝边、行高 24 | 不改识别与编辑逻辑——**P4 已完成** |
| 贴图 | 统一描边（黑 28% / 白 26%）+ 阴影；文字行距维持 1.0 | 不改缩放/透明度/穿透——**P7 已完成**（D-098 回退行距） |

## 7. 与 D-089 / D-090 / D-091 的一致性核对（2026-12-04 复核）

| 决策 | 令牌里怎么落 | 状态 |
|---|---|---|
| D-089 工具条 44pt 上限、图标 15、按钮 32×28、分组间距 8 | 新增 `Metrics.toolbarHeight / toolbarIconSize / toolbarButtonSize / toolbarGroupGap` | 已落 |
| D-089 四态 | `State.hoverFillAlpha 0.08 / pressedFillAlpha 0.14 / disabledAlpha 0.35`，悬停/按下叠 `label`，激活用 `Palette.accentFill`（原 `accent` 实测 2.68:1 不达标） | 已落（旧代码 0.28 迁移时改） |
| D-089 材质参数须实测 | 第 5 节：候选参数 + 三背景 + 文字 4.5:1 / 图标 3:1 分开判定 + 两级降级 | 已落 |
| D-090 样式面板 64pt、横向 | 新增 `Metrics.stylePanelHeight` | 已落 |
| D-090 8 + 更多、20 色不变 | 令牌层不涉及具体色值；`StylePanel` 的 20 色沿用原值，P3 只改排布 | 已落（P3） |
| D-090 200×200 小选区验收 | 新增 `Metrics.smallSelectionProbe` | 已落 |
| D-091 OCR 冻结 / 菜单栏不动 | 本设计系统不给这两处定义任何迁移项 | 符合 |
| D-091 不引第三方 UI 框架 | 令牌全是 AppKit 原生类型（`NSColor`/`NSFont`/`CGFloat`） | 符合 |
| D-092 材质定案（hudWindow + behindWindow + 70% 罩层 + 双色发丝边） | 第 5 节参数与实测表 | 已落（P2） |
| D-092 图标 15pt 与设置滑块共存 | `toolbarSymbolScale = 15/28`，符号随 `iconSize` 等比（22–36 → 11.8–19.3pt） | 已落（P2） |
| D-093 面板避让选区与工具条 | `StylePanelLayout` + 5 项单测 | 已落（P2） |
| D-094 主行 8 色 + 更多 popover + 选中双提示 | `StylePanel.primarySwatchIndexes`、`MoreColorsGridView`、`SwatchButton.draw` 双环 | 已落（P3） |
| D-094 20 色值与顺序冻结 | `Tests/StylePanelPaletteTests` 3 项断言 | 已落（P3） |
| D-095 OCR/表格只换皮 | 颜色/字号/圆角/边框/内边距五类改动，字符与复制逻辑零改动 | 已落（P4） |
| D-096 HUD 统一单行 44 / 两类按钮 | `HUDSurface` + `HUDMetrics` 被四个面板共用 | 已落（P5） |
| D-097 双把手时间轴 | `TrimTimeline` 替代 `NSSlider`，裁剪计算不变 | 已落（P6） |
| D-098 设置留白用容器、行距只局部 | wrapper 16pt + `SettingsInfoLabel` 3pt；全局行距 1.0 | 已落（P7） |

复核发现并修正的两处不一致：

1. 原第 5 节把 `.hudWindow` 写成结论——已改为候选 + 实测判据。
2. 原令牌只有视觉尺度、没有组件度量，44 / 64 这两个已拍板的数字无处安放——已补 `Metrics`。

## 8. 本阶段未做的事

- P1 阶段没有改动任何现有控件；P2 起按第 6 节逐项迁移，已完成主工具条（其余组件仍未动）。
- 决策已同步：**D-022 由 D-089 作废**，**D-024 的颜色区排列由 D-090 修改、其余约定继续有效**，边界见 D-091。三条均记录在 `DECISIONS.md`，本节不再等待确认。
- 没有引入第三方 UI 框架。
- 包体：P1 后 1.7MB；P2 增加毛玻璃/四态/两个自检文件后 1.8MB（Release，arm64 + strip）。
