# IMPLEMENTATION_AUDIT · looklook

> 阶段：P0（审计时点：2026-12-04，P0 结束时刷新为含 P1 代码的现状）
> 基线：`docs/PRODUCT_BASELINE_v3.md`（SnapStudio v3.0，产品名已映射为 looklook）
> 结论先行：审计时项目目录为**空目录**（无 git 仓库、无源码、无工程文件），因此不存在可继承实现，全部模块从 MISSING 起步。

---

## 1. 仓库与环境现状（审计时）

| 项 | 值 | 说明 |
|---|---|---|
| 项目根 | `/Users/liu/Documents/looklook` | 审计时仅含 docs/ 流程文档 |
| Git | 审计时无仓库 | P0 已 `git init`，未做任何历史改写 |
| 已有源码 | 无 | 非"改造既有工程"，是新建工程 |
| 系统 | macOS 15.7.5 (24G624) | 满足部署目标 macOS 14+ |
| Xcode | 16.0 (16A242d)，SDK macosx15.0 | 无 macOS 26 SDK，相关新 API 不可用 |
| 硬件 | Apple M1 Max，内置 3456×2234 Retina（单屏） | 多显示器真机验证需外接屏 → BLOCKED |
| 签名 | Apple Development `2064764503@qq.com`，Team `U9G2LM27F4` | 已验证构建产物签名，TCC 不会每次重编译重置 |
| 工程生成 | xcodegen，`project.yml` 为真相源 | `.xcodeproj` 为生成物 |

---

## 2. 对照基线的功能矩阵（P0 审计时 → 当前）

标记：`DONE` 已实现并有自动化证据 / `PARTIAL` 部分实现 / `MISSING` 未开始 / `BLOCKED` 代码已写但缺真机证据 / `NOT VERIFIED` 未验证 / `CONFLICT` 与基线冲突。

| 模块（基线 §12.2 / §15） | P0 审计时 | 当前 | 说明 |
|---|---|---|---|
| App 生命周期、菜单栏、无 Dock 图标 | MISSING | DONE | 进程启动存活验证通过；LSUIElement + accessory |
| 全局快捷键（唯一主入口 ⌥A） | MISSING | PARTIAL | 注册代码就位（KeyboardShortcuts 2.3.0）；"按下生效"需人机验证，BLOCKED |
| 屏幕采集（冻结画面） | MISSING | DONE | `SCScreenshotManager` 按像素尺寸采集，命令行自检通过（4112×2658，回读校验 true） |
| 选区几何 / 锚点 / 方向键微调 | MISSING | DONE | 纯逻辑，10 项单测通过 |
| 多显示器坐标与跨屏合成 | MISSING | PARTIAL | 几何与合成计划有单测；真机多屏 NOT RUN（当前单屏） |
| 窗口吸附（系统窗口信息） | MISSING | PARTIAL | 用 `SCShareableContent.windows`，不依赖 AX；真机 NOT RUN |
| 图标工具条（仅图标、无复制按钮） | MISSING | PARTIAL | 面板与布局完成；Tab 焦点遍历未实现（标 PARTIAL） |
| 双击复制并关闭 | MISSING | BLOCKED | 合成 + 剪贴板代码就位；跨应用粘贴需人工验证 |
| Esc 分层退出 | MISSING | PARTIAL | P1 只有"取消截图"一层；样式面板/绘制取消随 P2 补齐 |
| 保存（PNG + 回读校验） | MISSING | DONE | 编码/写入/重读单测通过 |
| 标注对象、选择、撤销重做 | MISSING | MISSING | P2 |
| 图片贴图 / 多贴图 / 穿透 | MISSING | MISSING | P3 |
| OCR（Vision）/ 文字贴图 | MISSING | MISSING | P4 |
| 表格推断 / 表格贴图 | MISSING | MISSING | P5 |
| 录屏 / 音频 / HUD / 裁剪 / GIF | MISSING | MISSING | P6 |
| 滚动长截图 / 固定栏识别 | MISSING | MISSING | P7 |
| 完整设置面板 / 迁移 | MISSING | MISSING | P8；P1 仅落最小配置模型 |
| 权限按需申请与降级 | MISSING | PARTIAL | 屏幕录制有检测与指引；AX/输入监控/麦克风随对应功能 |
| 日志与隐私红线 | MISSING | DONE | 只记阶段/错误码/尺寸，无像素与文本 |

---

## 3. 与基线的冲突与偏差（需要用户知情）

| # | 事项 | 现状处理 | 影响 |
|---|---|---|---|
| A1 | 基线 §3.3 要求工具条 Tab/Shift+Tab 焦点遍历 | P1 未实现，标 PARTIAL | 键盘可达性不完整，P8 补齐 |
| A2 | 基线 §3.5 "方向键逐像素微调"在选区未创建时无目标 | 仅在已有选区时生效 | 与预期一致，无功能缺失 |
| A3 | 基线 §2.5 Esc 分层的前两层（文本编辑、样式面板）在 P1 不存在 | P1 直接取消截图 | P2 落地时补齐分层，属于阶段范围而非删功能 |
| A4 | 未实现的工具条按钮（矩形/箭头/画笔/马赛克/文字/长截图/OCR/录屏/贴图） | 置灰 + 辅助功能标签，不做假动作 | 避免"看起来能用其实没实现"；P2–P6 逐个点亮 |
| A5 | 基线 §13.1 推荐 KeyboardShortcuts 并称"支持沙盒" | 采用 2.3.0，当前未开 App Sandbox | 沙盒决策留到 P0 矩阵书面确认（见 DECISIONS D-008） |

---

## 4. 未验证 / 阻塞清单（必须由用户操作或额外硬件）

| 编号 | 项目 | 状态 | 解除条件 |
|---|---|---|---|
| B1 | 屏幕录制授权弹窗与拒绝路径 | PASS（已授权） | 自检返回 granted；拒绝路径仍待复测 |
| B2 | 冻结画面是否与真实屏幕逐像素一致 | 部分 PASS | 尺寸与缩放正确；覆盖层绘制待人工目视 |
| B3 | 全屏 App 上覆盖层与工具条可见性 | NOT RUN | 需在全屏视频/浏览器中实测 |
| B4 | 多显示器（不同缩放）跨屏框选 | BLOCKED | 需外接第二块屏 |
| B5 | 双击复制后跨应用粘贴（Pages/微信/浏览器） | BLOCKED | 需人工粘贴验证 |
| B6 | 工具条在极小选区下的可读性 | PARTIAL | 布局有单测，视觉需人工确认 |
