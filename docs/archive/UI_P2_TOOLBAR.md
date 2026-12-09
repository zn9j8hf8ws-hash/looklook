# P2 主工具条改造报告（2026-12-04）

## 1. 结论先说

主工具条已按 D-089 / D-092 改完：毛玻璃底、四态按钮、44pt 高、分组间距 8pt，符号 15pt。
材质不是拍脑袋定的——白/黑/高饱和彩色三背景各压一遍，真屏抓图算对比度，9 组全部达标，最差 hudWindow/彩色底：图标 3.79:1、边界 3.61:1。

代码提交：`e49c63f`（在其之上还有一个文档提交，见第 6 节）。

## 2. 改了什么

| 文件 | 改动 |
|---|---|
| `looklook/Toolbar/ToolbarButton.swift`（新） | `NSButton` 子类，四态：悬停 8% 叠色 / 按下 14% / 激活 `accentFill` + 白图标 / 禁用 0.35 透明度；`NSTrackingArea` 处理悬停 |
| `looklook/Toolbar/CaptureToolbarPanel.swift` | 背景改 `NSVisualEffectView(.hudWindow, .behindWindow)` + `Palette.background` 70% 罩层；边框改双色发丝边（外黑 38% / 内白 30%）；高度 40→44、内边距 8、按钮间距 2、分隔线区 9pt；按钮 40×36→32×28 |
| `looklook/Toolbar/StylePanelLayout.swift`（新） | 样式面板落位：优先贴选区下沿，其次工具条下沿，再退到上方，每档都避开选区和工具条 |
| `looklook/UI/Theme.swift` | 新增 `Palette.accentFill`；`toolbarSymbolScale` 从 0.6 改为 `15/28`（默认 28 → 符号 15pt，符合 D-089；滑块 22–36 仍等比生效 11.8–19.3pt） |
| `looklook/Capture/CaptureSession.swift` | `showStylePanel` 改用 `StylePanelLayout`，多传 `toolbar` 一起避让 |
| `looklook/App/ToolbarContrastSelfTest.swift`（新） | `--selftest-toolbar-contrast`：3 材质 × 3 背景，真窗口 + 真抓图 + 逐按钮采样 |
| `looklook/App/ToolbarOcclusionSelfTest.swift`（新） | `--selftest-toolbar-occlusion`：200×200 选区 + 工具条 + 样式面板同场，真屏截图 |
| `looklook/App/UISelfTest.swift` | 工具条渲染 iconSize 16→28（贴近真实）；支持 `LOOKLOOK_TOOLBAR_ICON` 覆盖，便于同尺寸对比 |
| `looklook/main.swift` | 新增两个自检入口 |
| `Tests/StylePanelLayoutTests.swift`（新） | 5 项：底边 / 中间 / 顶边 / 四角 / 目标 64pt 高度 |

没动的：`ToolbarLayout`（翻转/贴边/跨屏逻辑一行没改）、工具条按钮行为与 `ToolbarAction` 列表、快捷键、菜单栏、OCR、样式面板内部布局（P3 再做）。

## 3. 测试结果

- XCTest：**158 项 0 失败**（原 153 + 新增 5 项落位测试）
- 回归脚本：`python3 scripts/regression.py --evidence build/evidence` → **25 项 0 失败**
- `--selftest-toolbar-contrast`：**9/9 PASS**（明细 `build/evidence/ui-p2/toolbar-contrast.md`）
- `--selftest-toolbar-occlusion`：**PASS**，面板压选区 false / 工具条压选区 false / 面板压工具条 false
- 包体：1.7MB → **1.8MB**（Release，arm64 + strip）

## 4. 证据图

| 图 | 路径 | 说明 |
|---|---|---|
| 改前/改后（浅色） | `build/evidence/ui-p2/compare-toolbar-light.png` | 同尺寸 453×44、同白底 |
| 改前/改后（深色） | `build/evidence/ui-p2/compare-toolbar-dark.png` | 同尺寸 453×44、同深底 |
| 白底实测 | `build/evidence/ui-p2/crop-toolbar-hudWindow-white.png` | 真屏，工具条压在纯白窗口上 |
| 黑底实测 | `build/evidence/ui-p2/crop-toolbar-hudWindow-black.png` | 真屏，压在纯黑窗口上 |
| 彩色底实测 | `build/evidence/ui-p2/crop-toolbar-hudWindow-color.png` | 真屏，压在高饱和红 #F05C6B 上 |
| 200×200 遮挡 | `build/evidence/ui-p2/occlusion-200.png` | 选区贴屏幕底边（最容易压图的一档），工具条翻到上方、面板再在其上 |

9 张 `crop-toolbar-<材质>-<背景>.png` 每次重跑自检都会覆盖重出。

## 5. 必须说清的三个坑（都写进 D-092 了）

1. `.withinWindow` 在透明窗口上拿不到背后内容 → 只能 `.behindWindow`。
2. 单靠 `.hudWindow`，白底上会糊成中灰，白图标只有 2.4:1 → 必须叠语义罩层。
3. 单色 1px 边必然有一侧失守（黑边压饱和红 2.4:1，白边压白底 0）→ 改双色发丝边。

另外，激活态原来是白图标压 `Palette.accent`，实测只有 **2.68:1**，换了深一档的 `accentFill` 才到 3.79:1。这一条是量出来的，不是看出来的。

## 6. 已知限制与未决

- `--selftest-ui` 是离屏渲染窗口，没有桌面可"毛玻璃"，所以 `dark/toolbar.png`、`light/toolbar.png` 里的底色是平的；真实材质效果看 `crop-toolbar-*` 那 9 张真屏图。
- 深色下 `Palette.surface` 与 `background` 几乎同色（浅色下 `background` 与 `elevated` 几乎同色），是系统语义色的真实行为；是否在此基础上做强分层，等你定。
- 工具条材质定的是 `.hudWindow`；`.popover` 与 `.elevated` 的数据也留在报告里，随时可切（切了要重跑自检）。

## 7. 下一步（等你确认后再动）

P3 样式面板：56→64pt、字号 10→11、颜色区 8 + 更多（20 色值不变）、白底改语义色。落位已在 P2 改成避开选区，P3 不必返工定位。
