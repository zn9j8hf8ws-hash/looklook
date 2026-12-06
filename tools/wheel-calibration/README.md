# 滚轮标定工具

量一件事：**滚轮事件里的 `scrollingDeltaY`（点）对应页面真正移动多少像素**，以及平滑滚动/惯性会带来多大偏差。
P3 长截图的新判断机制要靠这个系数当先验，没有实测数字之前不敢采用。

## 怎么跑

```sh
cd ~/Documents/looklook/tools/wheel-calibration
./run.sh 60 trackpad   # 触控板
./run.sh 60 mouse      # 普通鼠标滚轮
```

窗口会出现，里面是一张长页面。按你平时的方式上下滚，中间停下 1 秒左右再继续。60 秒够了。
结束后终端直接打印每段滚动的比值，数据留在 `data-trackpad/`、`data-mouse/`。

## 读结果

- **px/点**：一段滚动里 `ΔscrollY ÷ ΣscrollingDeltaY`。稳的话各段应该接近，取中位数当先验系数。
- **范围**：最小值到最大值的离散度。若某段明显偏小，多半是页面到底了；偏大则是惯性尾巴还在动。
- **惯性**：该段是否包含 momentumPhase 事件。含惯性的段比值会偏大，说明"用户手停了页面还在走"。

判据（和 P3 方案对齐）：
- 中位比值稳定、离散度 < 15% → 先验可以当裁判，周期性页面可依赖它消歧。
- 离散度 > 30% → 先验只能缩范围，不能单独裁决；周期性页面必须靠"保留帧 + 后续帧复核"。

## 已知边界

- 这一版用 WKWebView 装页面（Safari 内核），测的是 macOS 事件 → WebKit 滚动这条链。
- Chromium（Edge/Chrome）的滚动倍增与惯性曲线可能不同，需要另测；本目录不再保留那版代码，避免误用。
- 只能测"页面能滚"的场景；Finder、原生 App 用的是 NSScrollView，需要另行测量。
- 合成事件自检：`swift post_scroll.swift 20 6` 可以往当前窗口发假滚轮，用于验证采集链路。

## 文件

- `calibrate.swift` — 单进程采集器（窗口 + WKWebView + CGEventTap，两边同一系统时钟）
- `analyze.py` — 对齐两组时间戳，分段算比值
- `run.sh` — 跑一次采集并出表
- `post_scroll.swift` — 冒烟自检用，发合成滚轮事件
