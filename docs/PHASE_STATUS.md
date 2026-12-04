# PHASE_STATUS · looklook

> 每次阶段推进都更新本文件。标记遵循手册 §12：PASS / FAIL / BLOCKED / NOT RUN / NOT APPLICABLE。

## 当前状态

| 阶段 | 状态 | 门禁结论 |
|---|---|---|
| P0 审计与技术验证 | **DONE（含 BLOCKED 项）** | 工程可构建、路线有证据、未验证项已标注 |
| P1 截图框选与工具条 | **代码完成，门禁未过** | 真机链路 BLOCKED（屏幕录制授权） |
| P2 标注与编辑 | NOT STARTED | 依赖 P1 门禁 |
| P3–P8 | NOT STARTED | — |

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
| 单屏截图、框选、工具条、双击复制稳定 | **BLOCKED** | 需用户授权后实测 |
| 多显示器坐标有自动化测试 | PASS | ScreenGeometryTests 10 项 |
| 工具条无文字标签、无复制按钮 | PASS（代码层） | `ToolbarAction` 无 copy；按钮仅图标 |
| 复制失败不关闭内容 | PASS（代码层） | `performCopy` 失败不入 `finish()` |
| 无重复截图窗口/僵尸浮窗 | PASS（代码层） | `isRunning` + `didFinish` 双保险；真机待验 |

## 下一步

1. 用户授予屏幕录制权限 → 解除 B1/B2/B5。
2. 按 `P1_IMPLEMENTATION_REPORT.md` §6 逐条人工验收。
3. 全屏 App 覆盖层（B3）如失败，先修层级再进 P2。

## Git 检查点

- `P0+P1`：见 `git log --oneline`（首个提交为 `P0+P1: 工程骨架与截图主链路`）
- 已建 tag：`p0-done`（P0 审计与骨架）、`p1-code-complete`（P1 代码完成、门禁未过；**不是** p1-done）

## 阻塞清单（需要用户或硬件）

| 编号 | 事项 | 解除方式 |
|---|---|---|
| B1 | 屏幕录制授权 | 系统设置 → 隐私与安全性 → 屏幕录制 → 勾选 looklook → 重开应用 |
| B3 | 全屏 App 覆盖层 | 全屏播放视频时按 ⌥A 实测 |
| B4 | 多显示器 | 外接第二块屏（最好不同缩放比） |
| B5 | 跨应用粘贴 | 双击复制后在 Pages/浏览器/微信粘贴 |
