# looklook

macOS 14+ 截图/贴图工具。菜单栏常驻，按一个全局快捷键完成「框选 → 标注 → 长截图/OCR/录屏/贴图/保存」，普通截图双击选区即复制并关闭。

当前进度：**P0 完成，P1 代码完成（真机交互待人工验收）**。功能分阶段落地，阶段拆分不代表删功能。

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

- `⌥A`：开始截图（可在代码中改，设置界面在 P8）
- 拖拽框选；八个锚点调整；方向键微调 1pt，`Shift`+方向键 10pt
- 单击不拖：吸附鼠标下的窗口
- 双击选区 / `Return`：复制合成图到剪贴板并关闭
- 工具条：仅图标；`保存` 写 PNG 到桌面；其余图标在本阶段为禁用态，P2–P6 逐个点亮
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
