# P2 实施报告：标注与编辑（代码完成，待人工验收）

日期：2026-12-04　阶段：P2　状态：**代码完成 + 自动化验证通过 + 待用户真机验收**

## 1. 本阶段交付

| 能力 | 实现 | 位置 |
|---|---|---|
| 矩形（描边/填充/圆角） | ✅ | `Annotate/AnnotationRenderer.swift`、`Annotate/AnnotationPreviewDrawer.swift` |
| 箭头（实心/空心/细线） | ✅ | 同上 |
| 画笔（平滑轨迹、粗细） | ✅ | 同上 |
| 马赛克（像素化/模糊/纯色） | ✅ | 同上 |
| 文字（字号、粗斜、对齐、颜色、内联编辑） | ✅ | `Capture/SelectionOverlayView.swift` 的 `AnnotationTextView` |
| 撤销/重做（50 步、批量合并） | ✅ | `Annotate/AnnotationDocument.swift` |
| 对象选中/移动/缩放/删除 | ✅ | `Capture/CaptureSession.swift` 手势路由 |
| 每工具独立样式面板 | ✅ | `Toolbar/StylePanel.swift` |
| 复制/保存时把标注合成进图像 | ✅ | `CaptureSession.composeFinalImage()` |

## 2. 自动化证据

### 2.1 单元测试（L1）

```
Executed 36 tests, with 0 failures (0 unexpected) in 0.035 (0.050) seconds
Test Suite 'All tests' passed at 2026-12-04 11:15:25.244
```

新增 / 受影响用例：`AnnotationDocumentTests`（撤销栈、批量、选中、删除）、`AnnotationRendererTests`（基底朝向、矩形位置、箭头、画笔、马赛克、文字、**2x 缩放回归**）。

### 2.2 无界面渲染自检（L2）

命令：

```
looklook --selftest-annotate build/evidence
```

输出：

```
annotate-selftest: render 1200x800
annotate-selftest: objects added=5 afterUndo=4 afterRedo=5 -> ok
annotate-selftest: rect pixel=(255, 59, 48) -> ok
annotate-selftest: arrow pixel=(255, 59, 48) -> ok
annotate-selftest: pen pixel=(255, 59, 48) -> ok
annotate-selftest: text dark pixels=266 -> ok
annotate-selftest: mosaic changed 299/299 -> ok
annotate-selftest: wrote build/evidence/annotate-selftest.png -> ok
annotate-selftest: PASS
```

产物 `build/evidence/annotate-selftest.png`（1200×800，2x 画布）：矩形/箭头/画笔/马赛克/文字均落在正确位置，中文正常显示。

### 2.3 自检发现并修掉的真实缺陷

`AnnotationRenderer.flipped()` 只翻转 y、没乘缩放，导致 Retina 下矩形/马赛克/文字整体缩到 1/2 并偏左上；箭头与画笔因为各自乘了 scale 而看起来正常，掩盖了问题。已修复 + 加 2x 回归测试（详见 DECISIONS D-017）。

## 3. 交互约定（本阶段定版）

- 工具条点击标注工具 → 该图标高亮 + 样式面板吸附在其下方 6pt；再次点击同一工具回到「选择」。
- 绘制工具下拖动即画；画完对象自动选中，可直接拖框/拖锚点调整。
- 选择工具下：对象锚点 > 对象本体 > 选区锚点 > 选区内部 > 空白重开选区。
- 双击：命中文字对象 → 编辑；否则在选区内双击 → 复制并关闭（保留 P1 手感）。
- 键盘：⌘Z 撤销、⇧⌘Z 重做、Delete 删除选中对象、Esc 分层退出（样式面板 → 正在绘制 → 取消选中 → 取消截图）、方向键微调选区、Return 复制。

## 4. 尚未完成 / 已知缺口

| 项 | 说明 | 计划 |
|---|---|---|
| 对象层级调整 | 无「上移/下移一层」，多对象重叠只能靠删除重画 | P8 视需要补 |
| 多选 | 只支持单选 | 基线未要求，暂不做 |
| 样式面板实时改已有对象 | 只对「当前选中且同工具」的对象生效，选中态切走后改样式只影响新对象 | 先观察真实使用频率 |
| 颜色面板 NSColorWell | 在非激活面板里唤起系统取色器可能失焦，色板 6 色可覆盖多数场景 | 真机验收后再定 |
| 画笔压力/平滑强度 | 用固定二次贝塞尔平滑，未做压感 | 基线未要求 |

## 5. 人工验收清单（请按顺序点一遍）

1. ⌥L 截图 → 拖出选区 → 点「矩形」，在选区内拖一个框；再拖动框体、拖右下锚点改大小。
2. 点「箭头」画一条箭头；点「画笔」写一笔；看样式面板改线宽/颜色，新画的对象是否跟着变。
3. 点「马赛克」，在选区里拖一块，看内容是否被像素化。
4. 点「文字」，在选区里点一下，用中文输入法打字，Esc 结束；再双击这段文字看能否二次编辑。
5. ⌘Z 连按几次，确认按「一次操作一步」回退；⇧⌘Z 重做；选中对象按 Delete 删除。
6. 双击选区空白处（或按 Return）复制 → 到 Pages/微信/浏览器粘贴，确认标注在图上、位置正确。
7. 点保存图标，确认落盘图片带标注。
8. 全屏 App（视频/PPT）下重复第 1、6 步。

任何一步不符合预期，把现象记下来，我按现象定位修复，不改别的。

---

## 6. 第二轮改动（2026-12-04，按用户反馈与参考图 3/4/5）

| 需求 | 实现 | 位置 |
|---|---|---|
| 工具条按参考图 2 改 | 白色不透明底、细边、8pt 圆角、高度 34、紧凑间距、激活项蓝底白图标 | `Theme.swift`、`CaptureToolbarPanel.swift` |
| 滚轮改粗细 | 矩形/箭头 ±1pt、画笔 ±1pt、文字 ±1pt 字号、马赛克 ±0.1 强度 | `CaptureSession.handleScroll` |
| 选中箭头/画笔/马赛克/文字后双击页面即可完成截图 | 任意工具下双击选区 = 复制关闭；命中文字对象时优先进入编辑 | `CaptureSession.handleMouseDown` |
| 文字界面像图 3/4 | 文字对象四角手柄 + 右上角 ×删除；面板含 B/I/字体/字号/对齐；编辑中改字号实时生效 | `SelectionOverlayView`、`StylePanel` |
| 箭头像图 5 有多种 | 6 种头部（实心/空心/细线V/圆点/T形/双头），面板用形状图标按钮 | `AnnotationStyle.ArrowHead`、渲染器、预览、面板 |
| 颜色线宽下次截图不保留 | 样式仅存会话内存，不写盘；每次新会话回到默认 | 代码层本就无持久化 |
| 改样式不影响已画对象 | 删除 `updateStyle` 回改分支；文字对象例外（作用于该文字） | `CaptureSession.updateStyle` / `applyStyle` |

### 验证

- 单测：`Executed 36 tests, with 0 failures`（其中工具条高度断言改为读 `CaptureToolbarPanel.height`，不再写死）。
- 自检：`annotate-selftest: arrowheads [217, 247, 260, 253, 210, 257] -> ok`，6 种头部都有足量着色像素；整体 `PASS`。
- 产物：`build/evidence/annotate-arrowheads.png`（6 种箭头一行对照）。

### 这轮没做（明确记录）

- 旋转手柄（图 3/4 上方那个圆柄）：需要给对象加旋转角、命中测试与渲染变换，属模型新增能力。
- 工具条垃圾桶/更多动作：动作集合由基线固定。

## 7. 第三轮改动（2026-12-04，照 Snipaste 实机排列 + 旋转）

- 二级条改为左→右：**粗细（圆点直径）→ 工具专属 → 颜色（大色块 + 10×2 色板）**。
- 粗细、字号、马赛克强度全部改成圆点大小表达，不再出现数字。
- 新增对象旋转：`AnnotationObject.rotation` + 选中框上的旋转柄（Shift 吸附 15°），渲染/预览/命中/缩放/删除按钮全部跟随旋转。
- 测试：38 项全过（新增 `testRotationIsApplied`、`testHitTestFollowsRotation`）；`--selftest-annotate` 仍 PASS。


## 8. 第四轮：粗细无级 / 滚轮 / 右键结束 / 文字可编辑（2026-12-04）

| 用户要求 | 实现 | 验证 |
| --- | --- | --- |
| 最左粗细要无级、不要顿挫 | `lineWidth` 改连续 Double，范围 1–50pt，常量集中在 `AnnotationStyle` | 构建通过，滚轮累加无档位 |
| 最粗如图1、最细如图2 | 上限 50pt（约等于粗笔刷），下限 1pt（发丝） | 目测 + 上限常量单点 |
| 粗细是"一个圆点"，不用点，滚轮直接改 | 面板改单圆点（直径 4→22pt 映射 1→50pt）；滚轮在选区任意位置生效 | 构建通过 |
| 箭头改样式后没提示、图标不变，下次才生效 | 箭头按钮去掉选中高亮 | 代码审查 |
| 右键结束本次操作（文本录入时右键结束录入） | 右键分层：文字录入 → 正在画 → 选中态 → 退出截图 | 构建通过 |
| 文字的缩放/移动/旋转没出现 | 画完自动切回选择并保持选中；绘制工具点中已有对象改为选中拖动；文字缩放按比例改字号 | 构建通过，38 项单测全过 |

**未能完成的部分（如实记录）**：按要求尝试用 `omni_device_use` 直接操控本机 Snipaste 实测，但 Snipaste 2.11.3 是**只驻留菜单栏、无主窗口**的 agent，`gcu.getApp('com.Snipaste')` 因无窗口观察超时；尝试借 Finder 焦点按 F1 触发其全局热键也未出现可绑定窗口。本机无自动化入口，本轮细节依据用户提供的三张实机截图与官方文档核对，未做真机驱动。


## 9. 第五轮：按实机照片收紧面板（2026-12-04）

| 用户要求 | 实现 | 验证 |
| --- | --- | --- |
| 箭头选择别占那么多位置 | 改成一个三段分段控件（单向/双向/样式循环），选中段蓝底白图标 | 快照 `style-arrow.png` 宽 342（原 381），构建 + 单测通过 |
| 矩形不要那么多，一个矩形一个圆形 | 面板只留矩形/圆形两个形状按钮，去掉圆角四档与填充按钮 | `style-rect.png`；`testEllipseSkipsCorners` |
| 所有改粗细的地方按 1/5/10/15/20/30/40/50 调 | `lineWidthSteps` 固定档位，滚轮逐档跳并夹在两端；圆点直径按档位映射 | `testLineWidthSteps`（新增，40 项全过） |
