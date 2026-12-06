# looklook

macOS 截图 / 标注 / OCR / 录屏工具。菜单栏常驻，一个全局快捷键完成「框选 → 标注 → 长截图 / OCR / 录屏 / 贴图 / 保存」。

当前版本 `0.4.0 (150)`，254 项单元测试通过。版本变化见 [CHANGELOG.md](CHANGELOG.md)。

## 下载

已构建的 `looklook.app`（含 DMG 与 ZIP）在 [Releases](https://github.com/zn9j8hf8ws-hash/looklook/releases) 页面。产物只做本地签名、未公证，首次打开需要「右键 → 打开」，并在「系统设置 → 隐私与安全性 → 屏幕录制」里授权。

## 功能

- **截图**：拖拽框选、八锚点调整、方向键微调、单击吸附窗口；双击选区或 `Return` 复制并关闭
- **标注**：矩形、箭头（4 种预设）、画笔（标准 / 荧光笔 / 虚线 / 柔光）、马赛克、文字；选择工具下可移动、缩放、删除；`⌘Z` / `⇧⌘Z` 撤销重做
- **长截图**：滚动拼接，自动去重对齐
- **OCR**：本地文字识别，按行 / 按段选择复制、贴为文字、表格模式、文字列表
- **录屏**：MP4 / GIF，15 / 30 / 60 fps，可选系统声音、指针、点击高亮
- **贴图**：截图钉在屏幕上，多贴图统一管理
- **翻译**：选中文字调用系统翻译（本地语言包，macOS 15+，不联网）
- **设置**：通用 / 快捷键 / 截图 / 标注 / 输出 / 录屏 / 权限与诊断，支持按组或全部恢复默认

## 环境

- macOS 14.0+（翻译功能需要 15.0+）
- Xcode 16+
- [xcodegen](https://github.com/yonaskolb/XcodeGen)：`brew install xcodegen`

## 构建

```bash
xcodegen generate
xcodebuild -project looklook.xcodeproj -scheme looklook -configuration Debug \
  -derivedDataPath build/DerivedData -destination 'platform=macOS' build
open build/DerivedData/Build/Products/Debug/looklook.app
```

工程定义以 `project.yml` 为唯一真相源，改完要重新 `xcodegen generate`。

`project.yml` 里的 `DEVELOPMENT_TEAM` 是开发机上的 Team ID，自己构建时换成你的（或在 Xcode 的 Signing & Capabilities 里选自己的团队）。产物只做本地签名，未公证；拷到别的机器会被 Gatekeeper 拦，需要「右键 → 打开」。

首次运行要在「系统设置 → 隐私与安全性 → 屏幕录制」里勾选 looklook 并重开应用，否则只能拍到桌面壁纸。

## 测试

```bash
xcodebuild -project looklook.xcodeproj -scheme looklook -configuration Debug \
  -derivedDataPath build/DerivedData -destination 'platform=macOS' test
```

199 项，覆盖标注渲染、设置迁移、OCR 命中策略、长截图对齐、录屏切片等。

## 自检

不用点界面就能验证各条链路，产物默认写 `build/evidence/`：

```bash
APP=build/DerivedData/Build/Products/Debug/looklook.app/Contents/MacOS/looklook
$APP --version
$APP --selftest-capture  /tmp/cap.png        # 截图与编码
$APP --selftest-annotate /tmp/anno           # 标注渲染，含预览/导出一致性
$APP --selftest-settings /tmp/settings       # 设置七页渲染 + 配置落盘
$APP --selftest-translate "Hello world"      # 系统翻译链路（需已装语言包）
$APP --selftest-ocr      Tests/Fixtures/ocr /tmp/ocr
$APP --print-shortcut                        # 当前全局快捷键
```

`scripts/privacy_check.py` 检查源码里没有网络调用、日志不落内容、翻译只传选中文字。

## 快捷键

| 操作 | 默认 |
| --- | --- |
| 截图 | `⌥L` |
| 录屏 / 停止 | `⌥R` |

都在「设置 → 快捷键」里改。快捷键被别的软件占用时，系统不会报错，表现是按下无响应。

## 隐私

截图、OCR、标注、拼接全部在本机完成，代码里没有 `URLSession` / 网络请求；翻译走系统 `Translation` 本地语言包，只把选中的那几行字交给系统，不落盘、不上传。设置页自检抓图只抓自己的窗口，不拍桌面。

## 目录

```
looklook/       源码（App / Core / Capture / Annotate / OCR / Record / Pin / Output / UI）
Tests/          单元测试与图像 fixture
docs/           产品基线、决策记录、验收标准、阶段报告
scripts/        构建与隐私检查脚本
project.yml     工程定义（真相源）
```

## 文档

- `CHANGELOG.md` 版本与阶段变更记录
- `docs/ACCEPTANCE.md` 验收标准与本机实测记录
- `docs/DECISIONS.md` 技术决策（D-001 起）
- `docs/USER_GUIDE.md` 使用说明
- `docs/PRODUCT_BASELINE_v3.md` 产品与交互基线
- `docs/TECH_SPIKE_REPORT.md` 关键技术验证
- `docs/THIRD_PARTY_NOTICES.md` 依赖与许可证

## 依赖

- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts)（MIT）：全局快捷键
- 图像处理、OCR、编码均使用系统框架（AppKit / Vision / CoreImage / AVFoundation / Translation）

## 许可证

仓库暂未附许可证文件；在补充之前，默认保留所有权利。
