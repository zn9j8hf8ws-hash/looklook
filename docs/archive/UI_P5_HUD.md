# P5 录屏 / 长截图 HUD 视觉迁移报告（2026-12-04）

## 1. 结论先说

四个悬浮面板（录屏 HUD、标注态 HUD、长截图 HUD、长截图收尾条）原来各写各的高度、圆角、底色和按钮，现在全部落在同一个 `HUDSurface` + `HUDMetrics` 上：高 44、圆角 12、单行、按钮只有两类（28pt 圆形图标 / 26pt 文字胶囊）。功能、快捷键、按钮语义没动。

## 2. 改了什么

| 文件 | 改动 |
|---|---|
| `looklook/UI/HUDSurface.swift`（新） | `HUDMetrics`（44 / 12 / 12 / 26 / 28 / 4 / 黑 0.80 / 白 0.14）、`HUDSurface` 自绘圆角底、`HUDTextButton`、`HUDIconButton`、`NSImage.tinted(with:)` |
| `looklook/Record/RecordingHUD.swift` | 两行改单行：红点 10 + 计时 17pt 等宽 + 麦克风小图标 + 状态 11pt；右侧 4 个 28pt 圆图标（标注 / 暂停 / 停止 / 取消）；标注态换 4 个文字胶囊，宽度 340↔404 动态切换且保持窗口中心 |
| `looklook/Scroll/ScrollCaptureHUD.swift` | 改 `HUDSurface` 396×44，单行 + 完成 / 取消 |
| `looklook/Scroll/LongShotExitPanel.swift` | 改 `HUDSurface` 660×44，标题 + 说明垂直成块（整块 centerY），右侧 5 个胶囊，钉图为主按钮 |
| `looklook/Record/RecordingController.swift` | 启动时 `hud.setMicrophoneOn(audioSetup.microphone)` |
| `looklook/App/LongShotExitSelfTest.swift` | 补 `panel.show(detail:)` 与 `longshot-hud.png` 取证 |

## 3. 踩过的坑（都写进代码注释）

1. **窗口被 contentView 撑瘦**：直接 `contentView = root` 后，窗口按 `fittingSize` 收缩，`LongShotExitPanel` 一度只剩 620×16pt。修法：根视图显式加宽高常量约束 + `translatesAutoresizingMaskIntoConstraints = false`。
2. **状态文字被压成"录…"**：把所有压缩阻力设成 `.required` 过度，改成 `Priority(751)` + hugging `.defaultLow` 后正常。
3. **标注态胶囊压住状态文字**：4 个文字胶囊要 196pt，340 宽放不下，标注态窗口加宽到 404 并整体重排。

## 4. 测试与证据

- XCTest 全量 161 项 0 失败；回归 25 项 0 失败（含 `--selftest-record-hud`、`--selftest-scroll-exit`）。
- 证据：`build/evidence/ui-p5/hud-normal.png`(340×44)、`hud-annotate.png`(404×44)、`longshot-hud.png`、`longshot-exit-normal.png` / `-tall.png`(660×44)、`compare-hud-normal.png`、`compare-longshot-exit.png`。
- 对比图必须 `Image.alpha_composite` 到深底，否则透明 PNG 合成出白边。
