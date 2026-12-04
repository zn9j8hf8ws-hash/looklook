# 第三方代码与许可

本仓库整体为自己实现，仅长截图的滚动量估算与增量拼接**移植/改写了开源项目**，按 MIT 要求保留署名。

## ScrollSnap（MIT）

- 来源：https://github.com/brkgng/ScrollSnap
- 作者 / 版权：Copyright (c) 2025 Berker Gungor
- 许可：MIT License
- 用到的部分：
  - `ScrollSnap/Managers/StitchingManager.swift` 里的 `VisionOffsetEstimator`、`PixelOverlap` → 本仓库 `looklook/Scroll/ScrollOffsetEstimator.swift`
  - 同文件里的 `StitchingWorker`（增量合成、回滚保留、尾部 refresh、可靠锚点）→ 本仓库 `looklook/Scroll/ScrollCanvas.swift`
  - `Managers/ScrollingCaptureSession.swift` 的单帧在飞 + 定时请求节拍 → 本仓库 `looklook/Scroll/ScrollCaptureSession.swift`
- 改写内容：接口从 NSImage/CGPoint 换成 CGImage/Int；置信度语义改成 0…1；抓屏走本项目的 ScreenCaptureKit 封装（`SCContentFilter(excludingApplications:)` 直接排除本应用，不需要「捕获时让浮层穿透鼠标」那一套）。
- 每个被移植文件顶部另有注明来源与作者的注释。

MIT 许可正文：

```
MIT License

Copyright (c) 2025 Berker Gungor

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## 只用思路、未复制代码

- `macshot`（GPL-3.0）：只读了长截图的交互组织方式，未复制任何代码。
- `nasadudandu/screen-capture-macos`（Apache-2.0）：仓库 zip 拉不下来（404），未取到源码，暂未参考。

## 依赖

- `KeyboardShortcuts`（MIT）：⌥L / ⌥R 全局快捷键。
