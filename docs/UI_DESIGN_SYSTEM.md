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

## 5. 材质与降级方案（P2 用）

工具条用 `NSVisualEffectView`，参数先定成：

- `material = .hudWindow`（macOS 上最适合悬浮控件的材质，比 `.popover` 更不透明、比 `.menu` 更轻）
- `blendingMode = .withinWindow`，`state = .active`
- 叠一层 `Palette.elevated` 8% 罩色，压住背景纹理，保证图标对比度
- 边框 `Palette.border`，阴影走 `State` 那套

**降级触发条件**（必须实测，不许拍脑袋）：在纯白、纯黑、高饱和彩色三种背景上，图标与背景的对比度低于 3:1 时，把材质换成 `blendingMode = .behindWindow` 或直接退到 `Palette.elevated` 实心底。降级不影响布局。

验收方法：把工具条分别放到白底、黑底、彩色照片上各截一张，肉眼 + 采样对比度双重确认。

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

## 7. 本阶段未做的事

- 没有改动任何现有控件（`CaptureToolbarPanel`、`StylePanel`、HUD、设置窗口一行代码没动）。
- 没有作废 D-022 / D-024——那需要你确认后在 `DECISIONS.md` 里写新决策（见 `UI_DECISION_CONFLICTS.md`）。
- 没有引入第三方 UI 框架。
- 包体：新增令牌 + 两个自检文件后仍为 1.7MB（Release，arm64 + strip）。
