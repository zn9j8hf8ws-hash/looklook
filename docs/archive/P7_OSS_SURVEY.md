# 长截图：开源方案调研（2026-12-04）

只列和「滚动截图 + 拼接」直接相关的实现。判据：能不能取到源码、许可允许到什么程度、和我们技术栈是否同构。

| 项目 | 平台 / 栈 | 许可 | 源码 | 能借什么 |
| --- | --- | --- | --- | --- |
| [ScrollSnap](https://github.com/brkgng/ScrollSnap) | macOS / Swift + ScreenCaptureKit + AppKit | MIT | 有（zip 可取） | 三列加权偏移估算、Vision 只作提议、增量合成、单帧在飞节拍（**已移植**） |
| [screen-capture-macos](https://github.com/nasadunadu/screen-capture-macos) | macOS / Swift + ScreenCaptureKit | Apache-2.0 | 有（`codeload` zip，1.4MB） | 静态边带（固定表头/底栏）检测、边缘感知对齐、footer 累积裁剪、`detailScore` 空白帧守卫、像素预算校验（**已借鉴固定底栏**） |
| [ShareX](https://github.com/ShareX/ShareX) | Windows / C# | GPL-3.0 | 有 | 思路：抓帧之间就合成、auto ignore bottom edge、前两张比对判结束。**代码不能抄**（GPL 会传染） |
| [screenshot-stitcher](https://pypi.org/project/screenshot-stitcher/) | Python / OpenCV | 见 PyPI | 有（pip） | 思路：先裁稳定 UI chrome、重叠不足时挑「最干净的水平接缝」（接缝落在低结构行），而不是硬切 |
| [scrcap](https://www.kubre.in/work/scrcap/) | macOS / Swift | 未开源（作品集） | 无 | 仅交互参考：滚动抓取与延迟抓取并列在同一个工具条 |
| SnapInk / OpenFullPage | 浏览器扩展 | GPL-3.0 | 有 | 思路：截图期间先隐藏 sticky 元素、最后合成回顶部。原生侧做不到「隐藏 DOM」，只能事后裁 |

## 结论

原生 macOS 上真正能直接拿代码的只有前两个：ScrollSnap（MIT，估算+合成）和 screen-capture-macos（Apache-2.0，固定边带）。ShareX 功能最完整但 GPL，只能读思路自己写；浏览器扩展那套「抓之前隐藏固定元素」在原生截图里没有对应手段——我们能做的上限就是「事后识别 + 裁掉」。

## 采用记录

| 借鉴点 | 来源 | 落点 | 状态 |
| --- | --- | --- | --- |
| 三列加权误差、丢最差 1/3 行、Vision 只提议、容忍 6 灰度 | ScrollSnap（MIT） | `Scroll/ScrollOffsetEstimator.swift` | 已落地 |
| 增量合成、回滚不缩、尾部 refresh、可靠锚点 | ScrollSnap（MIT） | `Scroll/ScrollCanvas.swift` | 已落地 |
| 50ms 单帧在飞节拍 | ScrollSnap（MIT） | `Scroll/ScrollCaptureSession.swift` | 已落地 |
| 静态边带检测（逐行同位置差分 + 行结构、空白不算、中间必须有位移） | screen-capture-macos（Apache-2.0） | `Scroll/ScrollEdgeBands.swift` | 已落地（先只用于底部） |
| 底部固定栏只出现一次：首次识别即裁掉已拼尾巴，之后每帧跳过 | screen-capture-macos（Apache-2.0） | `Scroll/ScrollCanvas.swift`（`footerTrim`） | 已落地 |
| 静态边带「先切掉再估偏移」（顶栏一并切） | screen-capture-macos | `ScrollCanvas.cropContent` | 已落地 |
| 边缘感知对齐（把 detected insets 作为 profile 参与搜索，带惩罚项） | screen-capture-macos | 未做 | 待切片 2（我们目前是「先切边带」，比 profile 惩罚简单，够用） |
| 干净接缝（接缝落在低结构行） | screenshot-stitcher | 未做 | 待切片 2 的接缝纠错 |
| 像素预算校验（宽度×高度上限） | screen-capture-macos | 部分 | 我们只有 24000px 高度上限，未算像素总量 |
