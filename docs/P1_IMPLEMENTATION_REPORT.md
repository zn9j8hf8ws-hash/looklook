# P1_IMPLEMENTATION_REPORT · looklook

> 阶段：P1 工程骨架、截图框选与图标工具条
> 日期：2026-12-04
> 结论：**代码层完成；真机链路 BLOCKED**（屏幕录制授权需用户点击）。不宣称 P1 已通过门禁。

---

## 1. 阶段目标与范围

打通「全局快捷键 → 冻结画面 → 框选 → 图标工具条 → 双击复制并关闭」，并建立可长期维护的工程骨架（菜单栏生命周期、配置、日志、权限、输出）。

不包含：标注（P2）、贴图（P3）、OCR（P4）、表格（P5）、录屏（P6）、长截图（P7）、完整设置（P8）。

---

## 2. 完成情况

### 2.1 完成

| 项 | 实现位置 |
|---|---|
| 菜单栏常驻、无 Dock 图标 | `App/AppDelegate.swift`、`Info.plist`(LSUIElement) |
| 唯一全局快捷键 ⌥A（可改） | `Core/HotkeyCenter.swift` |
| 屏幕录制权限检测 + 指引 + 跳系统设置 | `Core/PermissionManager.swift` |
| 按显示器像素尺寸采集冻结画面 | `Capture/ScreenCapturer.swift` |
| AppKit ↔ Quartz 全局坐标转换 | `Capture/ScreenGeometry.swift` |
| 每屏一个覆盖层窗口 + 选区绘制 | `Capture/SelectionOverlayWindow.swift`、`SelectionOverlayView.swift` |
| 框选、八锚点调整、方向键微调（Shift 10pt）、双击/拖动移动选区 | `Capture/CaptureSession.swift` |
| 单击不拖 → 窗口吸附（系统窗口信息，不依赖 AX） | `Capture/ScreenCapturer.swift` + `WindowDetector` |
| 图标工具条（仅图标、无复制按钮、分组分隔、边界翻转） | `Toolbar/CaptureToolbarPanel.swift`、`ToolbarLayout.swift` |
| 双击选区复制最终画面并关闭 | `CaptureSession.performCopy()` |
| 复制失败保留界面并可重试 | 同上，失败走 `onError` 提示且不 `finish()` |
| 保存 PNG（写入后回读校验） | `Output/ImageEncoder.swift`、`NamingTemplate.swift` |
| Esc 取消、Return 复制 | `CaptureSession.handleKeyDown` |
| 防重入（重复按快捷键 / 二次截图） | `Capture/ CaptureController.isRunning` |
| 配置模型（最小可用 + 损坏备份） | `Core/Settings.swift` |
| 日志（无像素/文本） | `Core/Log.swift` |

### 2.2 部分完成

| 项 | 差距 |
|---|---|
| Esc 分层退出 | 只实现"取消本次截图"一层；样式面板与绘制取消随 P2 落地 |
| 工具条键盘可达性 | Tab/Shift+Tab 焦点遍历未实现（基线 §3.3），标 PARTIAL |
| 窗口吸附 | 逻辑就位，真机未验证；高亮只在未选区时显示 |
| 多显示器 | 几何与合成有单测，真机未验证（本机单屏） |

### 2.3 未完成（按阶段，不是删功能）

标注五件套与样式面板（P2）、贴图（P3）、OCR（P4）、表格（P5）、录屏（P6）、长截图（P7）、完整设置与迁移（P8）。工具条上对应按钮当前为**禁用态**，不做假交互。

---

## 3. 文件清单

新增源码 19 个：

```
looklook/main.swift
looklook/App/AppDelegate.swift
looklook/Core/Log.swift
looklook/Core/Settings.swift
looklook/Core/PermissionManager.swift
looklook/Core/HotkeyCenter.swift
looklook/Capture/ScreenGeometry.swift
looklook/Capture/ScreenCapturer.swift
looklook/Capture/CompositeComposer.swift
looklook/Capture/CaptureController.swift
looklook/Capture/CaptureSession.swift
looklook/Capture/SelectionOverlayWindow.swift
looklook/Capture/SelectionOverlayView.swift
looklook/Toolbar/ToolbarAction.swift
looklook/Toolbar/ToolbarLayout.swift
looklook/Toolbar/CaptureToolbarPanel.swift
looklook/Output/NamingTemplate.swift
looklook/Output/ImageEncoder.swift
looklook/Output/ClipboardService.swift
```

新增测试 2 个：`Tests/ScreenGeometryTests.swift`、`Tests/LayoutAndOutputTests.swift`
新增工程文件：`project.yml`、`looklook/Info.plist`（生成）
新增文档：本文件及 `IMPLEMENTATION_AUDIT.md`、`TECH_SPIKE_REPORT.md`、`DECISIONS.md`、`THIRD_PARTY_NOTICES.md`、`PHASE_STATUS.md`

---

## 4. 构建

```
环境：macOS 15.7.5 / Xcode 16.0 / SDK macosx15.0 / Apple M1 Max
命令：xcodebuild -project looklook.xcodeproj -scheme looklook -configuration Debug \
        -derivedDataPath build/DerivedData -destination 'platform=macOS' build
结果：** BUILD SUCCEEDED **（exit 0，warning 0）
产物：build/DerivedData/Build/Products/Debug/looklook.app
签名：Apple Development / TeamIdentifier=U9G2LM27F4 / Identifier=com.looklook.app
```

启动存活：`open` 后 3 秒 `pgrep -x looklook` → PROCESS_ALIVE。

---

## 5. 测试

```
命令：xcodebuild ... test
结果：Executed 23 tests, with 0 failures  (** TEST SUCCEEDED **)
```

| 测试类 | 数量 | 覆盖 |
|---|---|---|
| ScreenGeometryTests | 10 | 坐标互转、选区归一化/夹取/微调、锚点命中、缩放调整、单屏与混合缩放双屏合成计划 |
| ToolbarLayoutTests | 7 | 下方落位、上方翻转、右侧左移、极小选区贴边、跨屏目标屏、工具条尺寸计算 |
| NamingTemplateTests | 3 | 模板渲染、非法字符清理、未知占位符不崩 |
| ImageEncoderTests | 3 | PNG 可用性、编码非空、写入并回读校验 |

未覆盖（明确不谎报）：任何依赖真实屏幕、窗口层级、剪贴板跨应用的路径——单元测试无法覆盖。

---

## 6. 真机验证记录

| 场景 | 结果 |
|---|---|
| App 启动、无 Dock 图标、进程稳定 | PASS（有 `pgrep` 证据） |
| 签名稳定、Bundle ID 固定 | PASS（`codesign -dv` 证据） |
| 屏幕采集（命令行自检） | PASS：1 块屏，4112×2658，PNG 2.7MB，回读校验 true |
| 冻结画面像素一致性 | 部分 PASS：尺寸/缩放正确，目视待人工 |
| 按 ⌥A 拉起覆盖层、框选、双击复制 | **NOT RUN**：需人工操作（脚本化点击会动用户鼠标，不做） |
| 全屏 App 上覆盖层可见性 | **NOT RUN** |
| 多显示器跨屏框选 | **BLOCKED**（本机单屏，需外接） |
| 窗口吸附高亮 | **NOT RUN** |

按要求，以上不写成通过。

---

## 7. 风险

| 类别 | 风险 | 处置 |
|---|---|---|
| 权限 | 未授权时用户可能以为"按钮坏了" | 已有明确弹窗与系统设置跳转 |
| 层级 | `.screenSaver` 在全屏 App 上可能被系统策略压制 | P1 验收中优先验证；失败则尝试提升 level 或改面板策略 |
| 输入 | 跨屏拖拽是否连续接收事件未验证 | 已用全局鼠标坐标换算；真机复测 |
| 性能 | 每屏一张全分辨率位图常驻内存 | 4K 屏单张约 33MB；P7 长图时统一处理内存预算 |
| 隐私 | 截图期间其它 App 内容出现在冻结层 | 不上传、不写日志；覆盖层退出即释放 |

---

## 8. 已知问题

1. 热键被其它 App 占用时无提示（KeyboardShortcuts 不暴露注册失败）。复现：把 ⌥A 分配给别的 App 后按 ⌥A，looklook 无响应。
2. 工具条不支持 Tab 遍历按钮。
3. 选区拖到屏幕外时按边界裁剪，不会自动跨屏生长（跨屏需在另一块屏上起手）。
4. 未实现"上次选区复用"以外的记忆（不记忆样式，P2 才有样式）。

---

## 9. Git 检查点

`2116618`（P0+P1: 工程骨架与截图主链路）；tag：`p0-done`、`p1-code-complete`。

---

## 10. 下一阶段前置条件

1. 用户在系统设置中给 looklook 勾选「屏幕录制」，并重开应用一次。
2. 完成 §6 的 BLOCKED 项人工验收（至少：单屏截图、双击复制的跨应用粘贴、全屏 App 覆盖层）。
3. 多显示器验收需要外接屏；未接入前 P1 该条保持 BLOCKED。
4. 以上满足后才进入 P2（标注与编辑）。
