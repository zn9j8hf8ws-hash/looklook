# TECH_SPIKE_REPORT · looklook P0

> 时点：2026-12-04
> 原则：只有实际跑过并留下输出的才写 PASS；需要用户点系统弹窗或额外硬件的写 BLOCKED / NOT RUN。

---

## 1. 结论摘要

| 结论 | 内容 |
|---|---|
| 技术路线成立 | ScreenCaptureKit 单帧采集 + per-display 像素尺寸配置 + 自管 NSWindow 覆盖层，在当前 SDK 上可用 |
| 最大不确定项 | 不是截图本身，而是：① 全屏 App 上的覆盖层可见性 ② 长图帧配准（P7） ③ 录制中标注的合帧性能（P6B） |
| 当前阻塞 | 屏幕录制授权必须由用户在系统弹窗确认，Agent 无法代替点击；因此截图链路的真机效果目前是 BLOCKED，不是"通过" |
| 环境限制 | 本机仅一块内置屏（3456×2234，缩放 2x），多显示器验证需要外接屏 |

---

## 2. 逐项验证记录

### 2.1 工程可构建、可启动、签名稳定 — PASS

命令与结果：

```
xcodebuild -project looklook.xcodeproj -scheme looklook -configuration Debug \
  -derivedDataPath build/DerivedData -destination 'platform=macOS' build
→ ** BUILD SUCCEEDED **
```

```
codesign -dv --verbose=2 build/DerivedData/Build/Products/Debug/looklook.app
→ Identifier=com.looklook.app
→ Authority=Apple Development: 2064764503@qq.com (RRQHRV996V)
→ TeamIdentifier=U9G2LM27F4
```

```
open looklook.app; sleep 3; pgrep -x looklook
→ PROCESS_ALIVE
```

意义：签名身份稳定 + Bundle ID 固定，TCC 授权不会因每次重编译而重置。这是后续所有真机验收的前提。

### 2.2 静态屏幕采集 — PASS（命令行自检实测）

实现路径：`SCScreenshotManager.captureImage(contentFilter:configuration:)`，macOS 14.0 起可用；对每块显示器单独构造 `SCContentFilter`，`config.width/height` 设为 **显示器像素尺寸**（`display.frame × backingScaleFactor`），以避免已知的截图模糊问题。

实测（`looklook --selftest-capture`）：

```
permission: granted
displays: 1
display 1 frame=(0.0, 0.0, 2056.0, 1329.0) pixels=(4112.0, 2658.0)
wrote: /tmp/looklook-selftest.png verified=true
```

- 点尺寸 2056×1329、像素 4112×2658，缩放比 2x，与 `frame × backingScaleFactor` 一致 → 没有出现"截图模糊"的典型配置错误。
- 落盘 PNG 2.7MB，编码后回读校验通过 → 不是全黑/空白图。
- 按隐私规则未查看图像内容，只核对元信息后删除文件。

仍未验证：覆盖层 UI 交互（需人工拖拽）。

风险与对策：若授权后画面空白或分辨率不对，优先检查 ① 是否按像素尺寸配置 ② 是否被 `scalesToFit` 影响 ③ 是否采到了自己的覆盖层窗口。

### 2.3 多显示器坐标转换 — 单元测试 PASS，真机 NOT RUN

已用自动化覆盖：
- AppKit ↔ Quartz 矩形/点互转（含往返一致性）
- 反方向拖拽的选区归一化
- 越界夹取、最小尺寸、方向键微调不越界
- 双屏不同缩放比（2x + 1x）的合成计划：基准缩放比选取、源/目标矩形、拼缝按像素取整

未覆盖：真实双屏、旋转屏、热插拔后坐标缓存失效（属 P8 边界项）。

### 2.4 工具条布局 — 单元测试 PASS

覆盖：默认下方落位、下方不足翻至上方、右侧越界左移、极小选区贴边不出屏、跨屏时目标屏选择。

### 2.5 图像编码与回读校验 — PASS

命令与结果（单测）：

```
testPNGIsAlwaysAvailable / testWriteAndVerifyRoundTrip / testEncodeProducesNonEmptyData
→ 3 passed
```

`CGImageDestinationCopyTypeIdentifiers()` 运行时查询已接入 `ImageEncoder.availableFormats()`，不靠扩展名判断可写性。

### 2.6 剪贴板图像写入 — 代码就位，跨应用粘贴 NOT RUN

`ClipboardService` 写 `.png` 并回读校验；"能否粘贴到 Pages/微信/浏览器"必须人工验证，未执行。

### 2.7 全局快捷键注册 — PARTIAL

`KeyboardShortcuts` 2.3.0（MIT）已接入，默认 `⌥A`，随启动注册。
已验证：编译通过、启动无崩溃、注册调用不抛错。
未验证：实际按键是否触发（BLOCKED，同 2.2 的授权前置）。
已知限制：该库不暴露 Carbon 注册失败回调，热键被其他 App 占用时表现为"按下无响应"。计划 P8 增加触发自检并在设置页提示。

### 2.8 菜单栏应用生命周期 — PASS（有限）

启动存活、无 Dock 图标（accessory + LSUIElement）、菜单项构建完成。未验证：菜单点击、退出清理。

### 2.9 ImageIO 可写格式 — PASS

运行时列表可查；PNG 确定可用。HEIC/WebP 未在本机做真实编码测试，不宣称支持；P8 前只把通过真实写入+解码的格式列为可选。

### 2.10 GIF 依赖与许可证 — 决策已定，未实现

`gifski` 为 AGPL-3.0-or-later，闭源分发不可直接集成。顺序固定：先用系统 ImageIO 的 GIF 能力做质量/体积基准，不达标再评估等价授权方案。详见 `THIRD_PARTY_NOTICES.md`。

### 2.11 录屏 / HUD 排除 / 系统音频 — NOT STARTED

属 P6。P0 不提前写代码，避免用未验证的流配置堆出架构。

---

## 3. P1 开工前必须解决的前置条件

1. 用户授予屏幕录制权限（解除 B1/B2），否则 P1 所有真机验收项无法签字。
2. 需要一块外接显示器才能验收跨屏（B4）；否则该项一直标 BLOCKED，不得写成通过。
3. 全屏 App 覆盖层行为（B3）必须在 P1 内部解决；若 `collectionBehavior` 组合在全屏下失效，需改用 `NSWindow.Level` 提升或 App Exposé 兼容方案。

---

## 4. 证据目录

| 内容 | 位置 |
|---|---|
| 构建产物 | `build/DerivedData/Build/Products/Debug/looklook.app` |
| 测试输出 | 见 `P1_IMPLEMENTATION_REPORT.md` §5 |
| 工程定义 | `project.yml` |
| 依赖版本锁定 | `looklook.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` |
