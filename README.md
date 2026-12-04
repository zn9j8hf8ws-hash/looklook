# looklook

macOS 14+ 截图/贴图工具。菜单栏常驻，按一个全局快捷键完成「框选 → 标注 → 长截图/OCR/录屏/贴图/保存」，普通截图双击选区即复制并关闭。

当前进度：**P0–P7 收口，P8 切片 1、2 完成（打包待办）**。25 项回归全通、153 项单测通过；签名/公证按用户要求暂缓。详见 `docs/PHASE_STATUS.md`。

## 构建与运行

```bash
xcodegen generate                       # project.yml → looklook.xcodeproj
xcodebuild -project looklook.xcodeproj -scheme looklook -configuration Debug \
  -derivedDataPath build/DerivedData -destination 'platform=macOS' build
open build/DerivedData/Build/Products/Debug/looklook.app
```

首次使用需在「系统设置 → 隐私与安全性 → 屏幕录制」中勾选 looklook，然后重开应用。

## 测试

```bash
xcodebuild -project looklook.xcodeproj -scheme looklook -configuration Debug \
  -derivedDataPath build/DerivedData -destination 'platform=macOS' test
```

## 采集链路自检（不需要点界面）

```bash
./build/DerivedData/Build/Products/Debug/looklook.app/Contents/MacOS/looklook \
  --selftest-capture /tmp/looklook-selftest.png
```

输出显示器数量、点/像素尺寸与回读校验结果。退出码 0 表示采集与编码链路正常。

## 当前可用操作

- `⌥L`：开始截图（可在「设置 → 快捷键」改）
- 拖拽框选；八个锚点调整；方向键微调 1pt，`Shift`+方向键 10pt
- 单击不拖：吸附鼠标下的窗口
- 双击选区 / `Return`：复制合成图到剪贴板并关闭
- 工具条：仅图标；标注、长截图、OCR、表格、录屏、贴图、保存、复制均已可用（见下文与 `docs/USER_GUIDE.md`）
- `Esc`：取消本次截图

## 目录

```
looklook/          源码（App / Core / Capture / Toolbar / Output）
Tests/             单元测试
docs/              产品基线、执行手册、审计、验证、决策、阶段报告
project.yml        工程定义（真相源）
```

## 文档索引

- `docs/PRODUCT_BASELINE_v3.md` 产品与交互基线（冻结）
- `docs/EXECUTION_HANDBOOK.md` P0–P8 执行手册
- `docs/DEVELOPMENT_PROCESS.md` 本项目开发流程与门禁
- `docs/PHASE_STATUS.md` 当前阶段与阻塞项
- `docs/IMPLEMENTATION_AUDIT.md` 代码/基线对照
- `docs/TECH_SPIKE_REPORT.md` 技术验证证据
- `docs/DECISIONS.md` 技术决策记录
- `docs/THIRD_PARTY_NOTICES.md` 依赖与许可证

## 当前可用操作

- ⌥L 触发截图；拖动框选，单击自动识别窗口。
- 工具条：选择 / 矩形 / 箭头 / 画笔 / 马赛克 / 文字 ｜ 长截图 / OCR / 录屏 ｜ 撤销 / 重做 ｜ 关闭 / 贴图 / 保存 / 复制。
- 点标注工具 → 图标高亮，样式面板吸附在工具下方；再点一次回到「选择」。
- 选择工具下拖动对象本体移动、拖锚点缩放；Delete 删除选中对象。
- 文字：点「文字」后在选区点一下即可输入（支持中文输入法），Esc 结束；双击文字可再编辑。
- ⌘Z / ⇧⌘Z 撤销重做；Esc 分层退出；Return 或双击选区空白处复制并关闭。
- 复制/保存都会把标注合成进图像（Retina 按实际像素渲染）。

自检：

```
looklook --selftest-capture /tmp/out.png      # 截图链路
looklook --selftest-annotate build/evidence   # 标注渲染链路
looklook --print-shortcut                     # 当前主快捷键
```


## 界面快照自检

```bash
./build/DerivedData/Build/Products/Debug/looklook.app/Contents/MacOS/looklook --selftest-ui build/evidence
```

输出 `toolbar.png` 与 `style-{rect,arrow,pen,mosaic,text}.png`，用于和 Snipaste 实机截图逐项比对。
