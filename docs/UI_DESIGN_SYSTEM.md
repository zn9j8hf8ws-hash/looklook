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
| `Palette.surface` | 卡片、面板内部 | `controlBackgroundColor` | 同左 |
| `Palette.elevated` | 浮层/HUD/工具条降级底 | 近白 96% | #29292B 96% |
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

## 5. 材质与降级方案（P2 用，**参数未定，须实测**）

工具条候选参数：

- `material = .hudWindow`，`blendingMode = .withinWindow`，`state = .active`
- 叠一层 `Palette.elevated` 8% 罩色，压住背景纹理，保证图标对比度
- 边框 `Palette.border`，阴影走 `State` 那套

**这三个参数只是首选候选，不是结论**（D-089 明确要求实测）。验收办法：

1. 造三张背景：纯白、纯黑、高饱和彩色照片。
2. 工具条分别压在三种背景上各截一张图。
3. 分别采样后按内容判据判定，不套用同一个阈值：

   | 内容 | 最低对比度 | 采样对象 |
   |---|---|---|
   | 普通尺寸文字（≥ 13pt） | **4.5:1** | 文字笔画与底色 |
   | 大号文字（计时 17pt semibold） | 3:1 | 同上，仅作下限 |
   | 图标、控件边界、分隔线、状态点 | **3:1** | 图标描边与底色 |

4. 任一项不达标先降 `blendingMode = .behindWindow`，仍不达标就直接用 `Palette.elevated` 实心底（降级不影响布局与交互）。
5. 三种背景下的边框、阴影、圆角必须看起来是同一套，不能一个背景一个样。

## 6. 组件迁移映射（P2 起逐项执行）

| 组件 | 迁移内容 | 风险 |
|---|---|---|
| 主工具条 | 高度 40→44、图标 9.6→15pt、分组间距 1→8、加悬停/按下、材质底 | 定位/翻转/吸附需同步回归 |
| 样式面板 | 56→64pt、字号 10→11、色板常用 8 + 更多、白底改语义色 | 遮挡面积增加；滚轮调参不回归 |
| 录屏 HUD | 计时→17pt 等宽、按钮改圆形图标、加麦克风状态 | 不改按钮位置与行为 |
| 长截图 HUD / 收尾条 | 两行 + 进度条、尺寸统一 | 不改采集流程 |
| 裁剪窗口 | 双把手时间轴、按钮分主次 | 不改裁剪计算 |
| 设置 | 限宽 680、卡片分组、侧栏图标 | 7 页全量回归 |
| 贴图 | 统一描边 + 阴影；文字行距 1.15 | 不改缩放/透明度/穿透 |

## 7. 与 D-089 / D-090 / D-091 的一致性核对（2026-12-04 复核）

| 决策 | 令牌里怎么落 | 状态 |
|---|---|---|
| D-089 工具条 44pt 上限、图标 15、按钮 32×28、分组间距 8 | 新增 `Metrics.toolbarHeight / toolbarIconSize / toolbarButtonSize / toolbarGroupGap` | 已落 |
| D-089 四态 | `State.hoverFillAlpha 0.08 / pressedFillAlpha 0.14 / disabledAlpha 0.35`，激活用 `Palette.accent` | 已落（旧代码 0.28 迁移时改） |
| D-089 材质参数须实测 | 第 5 节：候选参数 + 三背景 + 文字 4.5:1 / 图标 3:1 分开判定 + 两级降级 | 已落 |
| D-090 样式面板 64pt、横向 | 新增 `Metrics.stylePanelHeight` | 已落 |
| D-090 8 + 更多、20 色不变 | 令牌层不涉及具体色值；`StylePanel` 的 20 色沿用原值，P3 只改排布 | 待 P3 |
| D-090 200×200 小选区验收 | 新增 `Metrics.smallSelectionProbe` | 已落 |
| D-091 OCR 冻结 / 菜单栏不动 | 本设计系统不给这两处定义任何迁移项 | 符合 |
| D-091 不引第三方 UI 框架 | 令牌全是 AppKit 原生类型（`NSColor`/`NSFont`/`CGFloat`） | 符合 |

复核发现并修正的两处不一致：

1. 原第 5 节把 `.hudWindow` 写成结论——已改为候选 + 实测判据。
2. 原令牌只有视觉尺度、没有组件度量，44 / 64 这两个已拍板的数字无处安放——已补 `Metrics`。

## 8. 本阶段未做的事

- 没有改动任何现有控件（`CaptureToolbarPanel`、`StylePanel`、HUD、设置窗口一行代码没动）。
- 决策已同步：**D-022 由 D-089 作废**，**D-024 的颜色区排列由 D-090 修改、其余约定继续有效**，边界见 D-091。三条均记录在 `DECISIONS.md`，本节不再等待确认。
- 没有引入第三方 UI 框架。
- 包体：新增令牌 + 两个自检文件后仍为 1.7MB（Release，arm64 + strip）。
