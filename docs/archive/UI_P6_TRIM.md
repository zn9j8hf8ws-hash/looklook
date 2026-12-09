# P6 裁剪窗口视觉迁移报告（2026-12-04）

## 1. 结论先说

裁剪窗口把系统 `NSSlider` 换成自绘双把手时间轴（区间 + 播放头），三个时间文案统一等宽字体同基线，加一条分隔线，`保存裁剪` 仍为默认按钮。裁剪算法、时长计算、导出流程一行没动。

## 2. 改了什么

| 文件 | 改动 |
|---|---|
| `looklook/Record/TrimTimeline.swift`（新） | `NSControl`：轨道 4pt、选中区间 accent 55%、播放头竖线 + 顶部圆点、两个白芯强调色环把手；`DragTarget {start,end,playhead}` 就近判定；`onSeek` / `onChange` |
| `looklook/Record/TrimWindow.swift` | 用 `TrimTimeline` 替换滑杆；`seek(to:)`、`rangeChanged`、`markStart/markEnd` 后 `syncTimeline()`；三个时间文案统一 11pt 等宽 + 同 centerY（起点左 / 当前中 / 终点右）；`NSBox` 分隔线；面板底与边走上令牌 |
| `looklook/App/RecordTrimSelfTest.swift` | `--selftest-trim-ui` 造 3s 样本跑界面取证 |

## 3. 踩过的坑

- 起止时间原来靠两个 `NSTextField` 手排，拖动时基线会跳。改成同一行 `NSStackView`、固定 `centerY`、`monospacedDigit` 后稳定。
- 把手命中判定不能按"离谁近"，要按"离哪个元素近"，否则在区间很短时抓不到端点；改为 `DragTarget` 三候选最近距离。

## 4. 测试与证据

- `--selftest-trim`（模型）、`--selftest-trim-ui`（界面）、`--selftest-record-trim`（真实裁剪）全 PASS，成片 1.5s。
- 证据：`build/evidence/ui-p6/record-trim-window.png`、`compare-trim-window.png`。
