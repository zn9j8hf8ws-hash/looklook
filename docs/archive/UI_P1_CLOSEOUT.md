# P1 设计系统收尾报告（2026-12-04）

范围：只建立设计令牌与验收口径，**没有改动任何既有界面控件**。
状态：P1 收尾完成，P2（主工具条）未开始，等待确认。

---

## 1. Git

| 用途 | 提交 | 说明 |
|---|---|---|
| P0 审计 | `45785fd` | `docs/UI_VISUAL_AUDIT.md` + 深浅色证据 |
| 自检入口 | `ef4d4d1` | `--selftest-pin`、`--selftest-longshot-exit`、设置 7 页 |
| P1 令牌 | `6849bfe` | `Theme` 五个令牌命名空间 + 对照板自检 |
| 决策同步 | `a4f0a64` | 作废 D-022、修改 D-024 颜色区、新增 D-089/090/091 |
| 本次收尾 | 见 `git log -1` | 对比度判据拆分、文档过期表述修正、收尾报告 |

分支 `main`；工作区提交后干净。

## 2. 测试结果

| 项 | 结果 |
|---|---|
| XCTest 全量 | **153 项 0 失败** |
| 25 项集成回归 | **25 项 0 失败** |
| `--selftest-theme` 浅色 | PASS，文件已生成 |
| `--selftest-theme` 深色 | PASS，文件已生成 |
| 包体（Release arm64 + strip） | 1.7MB（与 P0 持平） |

## 3. 主题对照图（已解码核验，不是"编译通过即算过"）

| 模式 | 路径 | 尺寸 | 大小 | 平均亮度 | 右上角背景像素 |
|---|---|---|---|---|---|
| 浅色 | `build/evidence/ui-p1/light/theme-sheet.png` | 900×780 | 73KB | 230.1 | rgb(236,236,236) |
| 深色 | `build/evidence/ui-p1/dark/theme-sheet.png` | 900×780 | 75KB | 56.1 | rgb(50,50,50) |

核验方式：把两张 PNG 重新解码成位图，计算全图平均亮度并采样右上角留白像素。两张图的亮度差 4 倍以上、背景像素值不同、MD5 不同，证明**确实是浅色和深色两张独立生成的真图**，不是同一张复制或空白。

浅色通过 `defaults write com.looklook.app NSRequiresAquaSystemAppearance -bool YES` 在 app 域强制，取完即删，未改系统外观设置。

## 4. 本次修正的内容

1. **对比度判据按内容拆分**（原来统一 3:1）
   - 普通尺寸文字（≥13pt）：**4.5:1**
   - 大号文字（计时 17pt）：3:1 作为下限
   - 图标、控件边界、分隔线、状态点：**3:1**
   - 采样对象写明（文字笔画 vs 底色、图标描边 vs 底色），避免"拿整块区域平均"糊过去。
2. **UI_DESIGN_SYSTEM.md §8 过期表述**：删掉"没有作废 D-022 / D-024，等待确认"，改为已落地的 D-089 / D-090 / D-091 状态。
3. **三份文档一致性**：`UI_DECISION_CONFLICTS.md` 顶部加了时效说明，标明三项已确认并落为 D-089/090/091，历史结论不改写；`DECISIONS.md` 的 D-089 同步改成 4.5:1 / 3:1 分离判据。

未新增决策条目，未改动已确定的决策内容。

## 5. 文档变更清单

| 文件 | 变更 |
|---|---|
| `docs/DECISIONS.md` | D-022 标注作废；D-024 标注颜色区被修改；新增 D-089 / D-090 / D-091；D-089 对比度改为分离判据 |
| `docs/UI_DESIGN_SYSTEM.md` | 新增 `Metrics` 说明与一致性核对章节；材质验收改为分离判据表；§8 过期表述修正；第 5 节参数定性为候选 |
| `docs/UI_DECISION_CONFLICTS.md` | 顶部加时效说明（三项已确认） |
| `docs/archive/UI_P1_CLOSEOUT.md` | 本文件 |
| `looklook/UI/Theme.swift` | 新增 `Palette / Typography / Spacing / Radius / State / Metrics` |
| `looklook/App/ThemeSheetSelfTest.swift` | 新增 `--selftest-theme`：令牌对照板，含组件度量行 |

## 6. 停在哪里

P2（主工具条）未开始。动 `CaptureToolbarPanel` 之前需要确认：

1. 两张对照图是否认可（尤其深色下 `surface` 与 `background` 几乎同色，这是 macOS 原生行为，不是笔误）。
2. P2 交付时我会给：白底/黑底/彩色三背景的材质实测图与对比度数值、200×200 小选区遮挡截图、边缘翻转与吸附回归结果、修改前后对比图。
