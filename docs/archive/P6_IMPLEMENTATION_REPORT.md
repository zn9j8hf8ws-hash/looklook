# P6 实施报告 · 录屏第一切片

> 对应 `EXECUTION_HANDBOOK.md` §9。第一切片只做「区域录屏 + HUD + 暂停无空洞 + MP4 存盘」，音频、标注合成、录后裁剪、GIF 留给后续增量。

## 1. 已交付

| 能力 | 实现 | 证据 |
|---|---|---|
| 区域选择（压暗 + 拖选 + 回车/Esc） | `Record/RecordRegionPicker.swift` | 手工验收 |
| 3 秒倒计时 | `RecordingController.prepare(region:countdown:)` | `--selftest-record-flow` |
| ScreenCaptureKit 采集 | `Record/RecordingSession.swift` | 同上 |
| H.264 MP4 写盘（码率随分辨率、60 帧关键帧） | 同上 | 文件可播，AVAsset 复核 |
| 暂停 / 继续，暂停区间从时间轴压掉 | `pause()` / `resume()` / `pausedAccumulated` | `--selftest-record` 墙钟 4.54s → 采集 3.49s |
| HUD：计时、暂停/继续、停止、丢弃，可拖动 | `Record/RecordingHUD.swift` | `record-hud-frame-notexcluded.png` |
| HUD 不入镜 | 以 `windowNumber` 交给 `SCContentFilter(excludingWindows:)` | `record-hud-frame.png` vs 未排除那张 |
| 结束自动存到 `~/Movies`，命名 `looklook_yyyyMMdd_HHmmss.mp4` | `RecordingController.outputURL()` + `NamingTemplate` | `--selftest-record-flow` |
| 菜单入口「录制屏幕区域…」 | `App/AppDelegate.setupStatusItem()` | 手工验收 |

全量单测 **97 项通过**（本切片未新增单测，几何换算走的是既有 `ScreenGeometry`）。

## 2. 两个踩到的真问题

**（1）`SCStreamConfiguration.sourceRect` 的单位不可靠。** 第一版按「显示器本地点、原点左上」写，录出来的画面整体偏到屏幕下半部分；改成乘缩放当像素传，`startCapture` 直接报「参数无效」。同一台机器上 `SCDisplay.frame` 与 `display.width/height` 返回的都是点（2056×1329），但 `SCScreenshotManager` 与 `SCStream` 对 `sourceRect` 的解释并不一致。

结论：**不用 `sourceRect`**。改为整屏采集（`width/height` = 显示器点宽 × 缩放），每帧用 `CIImage.cropped(to:)` 裁出选区再渲染进 `AVAssetWriterInputPixelBufferAdaptor` 的像素缓冲池。裁剪比例由「首帧像素宽 ÷ 显示器点宽」现算，不猜缩放系数。代价是每帧多一次 GPU 拷贝，M1 Max 上 4K@30 无压力。

**（2）像素缓冲适配器不能省。** 直接把 SCStream 的 `CMSampleBuffer` 塞给 `AVAssetWriterInput.append`，前 3 帧后即失败（`status=3`，错误信息只有「The operation could not be completed」）。换 `AVAssetWriterInputPixelBufferAdaptor` + 池化缓冲后稳定。另外 H.264 要求偶数边长，选区宽高按 `& ~1` 取偶。

## 3. 时间轴约定

- 采集侧记录 `startPTS` 与累计暂停时长 `pausedAccumulated`（host clock）。
- 输出时间戳 = `pts - startPTS - pausedAccumulated`，负值夹到 0；暂停期间直接丢帧，不写空洞。
- 实测：墙钟 4.54 s（含 1.00 s 暂停）→ 采集 3.49 s、AVAsset 时长 3.52 s，两者差 30 ms 以内。

## 4. 自检入口

| 命令 | 验证什么 |
|---|---|
| `--selftest-record build/evidence` | 录 2s → 暂停 1s → 继续 1.5s，比对墙钟/采集/AVAsset 时长与帧数 |
| `--selftest-record-hud build/evidence` | 把 HUD 摆进录区正中，验证裁剪落位与 HUD 排除（`LOOKLOOK_HUD_EXCLUDE=0` 可关掉排除做对照） |
| `--selftest-record-flow` | 控制器整链路：HUD → 启动 → 录 2.5s → 停止 → 落盘 `~/Movies` |
| `--selftest-record-click <dir>` | 注入一次点击，抽「有光圈/已淡出」两帧，留证据图 |
| `--selftest-record-audio <dir>` | 录 4s 并放两声提示音，逐轨解码算峰值，验证双音轨 |
| `--selftest-trim <dir>` | 录 3s → 裁 0.5~2.0s 导出，比对成片时长（1.50s）、轨道数、文件大小 |
| `--selftest-trim-ui <dir>` | 开裁剪窗口并截图，走「设为起点/终点 → 保存裁剪」，验证窗口与导出串联 |
| `--selftest-record-trim <dir>` | 真实链路：控制器录 3s → 弹裁剪窗口 → 截图 → 裁 0.6~2.2s → 落盘，校验时长/临时文件清理 |

## 4.1 音频（第二切片，2026-12-04）

| 能力 | 实现 | 证据 |
|---|---|---|
| 系统声音 | SCStream `capturesAudio` + 一条 AAC 轨（48k 立体声） | 轨 1：2 声道，峰值 0.198 |
| 麦克风 | 独立 `AVCaptureSession` + 第二条 AAC 轨（48k，声道数按设备） | 轨 2：1 声道，峰值 0.294 |
| 两个开关互不影响 | 菜单「录制声音 → 系统声音 / 麦克风」，存 `RecordingSettings` | 手工验收 |
| 麦克风未授权 | 自动降级成只录系统声音，只记日志，不拦截录制 | 代码路径 + 手工验收 |
| 暂停对音频同样生效 | 音频走与画面同一套 `startPTS - pausedAccumulated` 平移 | 墙钟 4.53s（含 1s 暂停）→ 音频时长 3.52s |

默认值：**系统声音开、麦克风关**。麦克风开着会和系统声音叠成回声，且涉及隐私，必须用户主动打开。

不用 ScreenCaptureKit 的 `captureMicrophone`：macOS 15 那一路会把麦克风混进系统声音的同一条音频流，两个开关就没法独立，所以麦克风改用独立采集会话、单独一条轨（播放器会自动混音）。

踩坑：`AVCaptureAudioDataOutput` 的 delegate 是**弱引用**，写成局部变量会立刻释放，表现为「会话在跑、连接已启用，但一帧都不来」。必须由持有方强引用。

## 4.2 鼠标指针与点击高亮（第三切片，2026-12-04）

| 能力 | 实现 | 证据 |
|---|---|---|
| 鼠标指针入镜 | `SCStreamConfiguration.showsCursor`，菜单「录制选项 → 显示鼠标指针」，默认开 | 手工验收 |
| 点击高亮 | 全局监听鼠标按下 → 把光圈**烧进视频帧**（不是屏幕上的浮层） | `record-click-frame.png`；`ClickHighlightTests` 7 项 |
| 光圈动画 | 0.1s 弹出放大 → 保持 → 0.5s 淡出；半径 26pt；深色描边打底，浅色背景也看得见 | 抽帧目视 |
| 暂停/选区外点击 | 暂停期间的点击直接丢；选区外的点击忽略 | 代码路径 |
| 无辅助功能授权 | 静默跳过高亮，录制照常；菜单里打开高亮时会提示去授权 | `Log.capture.info("click highlight skipped…")` |

实现要点：点击坐标从 AppKit 全局坐标转 quartz，再按「选区 → 成片像素」换算，最后翻成 CIImage 的左下原点；合成用预渲染的 128×128 圆环图做缩放 + `CIColorMatrix` 改透明度，每帧只多一次 GPU 合成，不重建矢量图形。

选择烧进画面而不是屏幕上飘一个光圈：录的时候屏幕保持干净，用户自己看不会被打扰，成片里又一定存在。代价是需要重编码一帧一次，实测 30fps 无掉帧。

## 4.3 录后裁剪（第四切片，2026-12-04）

| 能力 | 实现 | 证据 |
|---|---|---|
| 录制先写临时文件 | `RecordingController.tempURL()` → `$TMPDIR/looklook-record-<UUID>.mp4` | 自检校验无残留 |
| 停止后弹裁剪窗口 | `TrimWindow`（560×430）：预览 + 播放头 + 播放/设为起点/设为终点 + 三个出口 | `record-trim-flow-window.png` |
| 保存裁剪 | `VideoTrimmer.export` 走 `AVAssetExportPresetHighestQuality` 重编码，落 `~/Movies` 后删临时文件 | 2.70s → 1.60s；`record-trim-flow-frame.png` |
| 使用原片 | 直接 move 到 `~/Movies`，不重编码 | 代码路径 |
| 丢弃 | 删临时文件，不留痕 | 代码路径 |
| 区间夹取 | `clampedRange`：夹 [0,duration]，最短 0.3s，否则拒绝 | `VideoTrimmerTests` 5 项 |
| 自检模式 | `testCompletion != nil` 时跳过弹窗，直接落盘 | 既有 `--selftest-record*` 全绿 |

为什么重编码：关键帧间隔 60 帧（≈2s），passthrough 只能从关键帧切，掐头去尾会多切一两秒；重编码代价是导出耗时随片长线性增长。

不做逐帧微调与时间轴缩放：录屏后的动作只有「去掉开头等待、结尾啰嗦」，做成编辑器就跑偏了（D-063）。

一个测试侧坑：裁剪窗口回调在主队列 block 里执行，里面再套 `RunLoop.main.run` 等 AVPlayer 加载是没用的——嵌套 run loop 不抽干主队列，`AVPlayerItem.status` 会永远停在 0（unknown）。自检改成「回调只取窗口引用，驱动逻辑放外层」，状态立刻变 1。真机走正常事件循环，不受影响。

## 4.4 录制范围边框（2026-12-04）

| 能力 | 实现 | 证据 |
|---|---|---|
| 倒计时起就显示范围 | `RecordingRegionFrame`：红边 + 四角角标，置顶不吃鼠标 | `region-frame.png` |
| 不入镜 | windowNumber 与 HUD 一起排除 | `record-trim-flow-frame.png` 边缘无红边 |
| 选区拖动跟手 | 压暗改用 CALayer + evenOdd mask，拖动只改路径 | D-065 |

## 4.5 录制期标注（2026-12-04）

| 能力 | 实现 | 证据 |
|---|---|---|
| 进/出标注态 | HUD「标注」按钮，切换成「箭头 / 方框 / 清空 / 完成」 | `hud-normal.png` / `hud-annotate.png` |
| 画箭头 / 矩形 | `AnnotationPadWindow` 盖住录区，标注态才吃鼠标；⇧ 临时切矩形 | `--selftest-record-annotate` PASS |
| 烧进成片 | `RecordingAnnotationStore` 预渲染 + 每帧 alpha 合成 | 显示期红像素 15807，淡出后 86 |
| 停留与淡出 | 停留 3s，再用 0.5s 淡出 | 同上 |
| 不入镜的浮层 | pad windowNumber 一并排除 | 抽帧无浮层残影 |

限制（明确接受）：标注态占用鼠标，期间不能操作被录的应用；文字标注未做。

## 5. 未做（后续增量）

1. 系统声音按应用过滤（现在整机混音）。
2. 录制期文字标注（箭头/方框已做，见 §4.5）；功能键 overlay（默认关）。
3. 裁剪的逐帧步进 / 时间轴缩放（明确不做，见 D-063）。
4. GIF 导出（ImageIO 原生方案优先）。
5. 录制快捷键（如 ⌥R）与录制中全局停止键。
6. 多显示器选区与跨屏录制（当前只在单屏内框选，多屏能力的既有 BLOCKED 项不变）。
7. 保存位置可配置（当前固定 `~/Movies`，命名走 `NamingTemplate` 但未读 `OutputSettings`）。
8. 长录制导出的耗时与进度（当前只有转圈，没有百分比/取消）。

## 6. 手工验收清单

1. 菜单栏 → 「录制屏幕区域…」，整屏压暗，拖出矩形，回车。
2. HUD 出现并在录区上方，倒计时 3/2/1 后开始计时。
3. 录制中改窗口内容 → 暂停 3 秒 → 期间继续改内容 → 继续录 3 秒 → 停止。
4. 播放成品：暂停那 3 秒的内容不应出现，前后画面直接接上。
5. 成品里看不到 HUD 自己；HUD 拖进录区也不应被录进去。
6. 文件落在 `~/Movies/looklook_日期_时间.mp4`，Finder 自动选中。
7. 点「丢弃」应无残留文件。
8. 停止录制后应弹「裁剪录制」窗口，预览有画面、能播放；拖播放头到某处点「设为起点」，再拖到后面点「设为终点」，两个标签随之变化。
9. 点「保存裁剪」→ 转圈 → Finder 出现成片，时长等于区间长度；`$TMPDIR` 下 `looklook-record-*` 应已清空。
10. 再录一次，直接点「使用原片」，成片时长应等于录制时长（不裁剪）。

## 4.6 「标注」入口可见性修复（2026-12-04）

用户实测反馈看不到标注入口。定位结果是按钮真的没显示，不是用户没找到：`RecordingHUD.show(text:detail:)` 会把「暂停 / 标注」一并隐藏，而启动采集时的调用顺序是「先露控件、再改文案」，文案那一下把控件又藏了回去，整个录制过程只剩「停止 / 丢弃」。

修复后 HUD 状态只有两条显式路径：

| 阶段 | HUD 内容 |
| --- | --- |
| 倒计时 | 红点 + 秒数 + 「n 秒后开始录制」+ 停止 / 丢弃 |
| 录制中 | 红点 + 计时 + 「录制中」+ **标注 / 暂停 / 停止 / 丢弃** |
| 标注态 | 红点 + 计时 + 箭头 / 方框 / 清空 / 完成 |

实拍证据（真起录制、整屏截图，不是离屏渲染）：

- `build/evidence/record-live-screen.png`：录制中 HUD，四个按钮齐全。
- `build/evidence/record-live-annotate.png`：进标注态后 HUD 切成箭头/方框/清空/完成，屏幕上一条红色箭头已经画出来。
- `build/evidence/hud-live-crop.png`、`hud-live-annotate-crop.png`：同上两张的 HUD 局部放大。

回归测试 `RecordingMarkTests` 增至 8 项，其中 `testHUDShowsAnnotateWhenCaptureStarts` 锁「改文案不能把暂停/标注藏回去」，`testHUDHidesControlsDuringCountdown` 锁倒计时只留停止/丢弃。全量 121 项通过。

## 4.7 标注方向修复：预览上下镜像（2026-12-04）

用户反馈「标注里面的操作是相反的」。这是一次坐标系双翻转：flipped 视图里鼠标点已转成 y 向下，绘制时又手动 `scaleBy(x: 1, y: -1)`，屏幕上标注相对鼠标上下镜像。成片合成路径只翻一次，一直是对的，所以现场表现是「录制时看着反、成片却正」。

修复后一致：屏幕上画在哪、成片里就在哪（`--selftest-annotate-pad` 的尖端落在鼠标终点，右上角密度 516 vs 左下角 315；`record-live-annotate.png` 里箭头从注入点起、到注入点止）。

新增 `--selftest-view-coords`：直接量 `convert(point, from: nil)` 与 draw 时 CTM，避免再凭注释里的假设判断坐标系。全量单测 122 项通过（新增 `testRasterizeKeepsOrientation`）。

## 4.8 录制快捷键 ⌥R（2026-12-04）

同一个键承担开录与停止：录制中按下直接停（等价 HUD 的「停止」），这样光标在被录应用里也能收工，不必再去摸 HUD。倒计时与封盘阶段忽略，判据是纯函数 `RecordingController.hotkeyAction(isRecording:isBusy:)`，`RecordHotkeyTests` 4 项覆盖。

运行日志可核对注册结果：

```
[com.looklook.app:hotkey] hotkey registered: ⌥L record=⌥R
```

## 4.9 GIF 导出（2026-12-04）

裁剪窗口左下多了「导出 GIF」。`GIFExporter` 用 ImageIO 直接写：默认 10 帧/秒、最大宽 720、无限循环，帧延迟等于 1/fps。导出后原 mp4 仍然落到 `~/Movies`，GIF 放到你选的路径。

自检 `--selftest-gif` 的结果（真录 2 秒，8fps，限宽 360）：

| 项 | 值 |
| --- | --- |
| 写入 / 读回帧数 | 14 / 14 |
| 首帧尺寸 | 360×240 |
| 循环次数 | 0（无限） |
| 文件大小 | 18 KB |

证据：`build/evidence/record-gif.gif`、`record-gif.md`。全量单测 129 项通过。
