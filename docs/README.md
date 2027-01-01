# 文档索引

四十多份文档按「还活着 / 只在当时有意义」分两摞。**改代码前先看第一摞**，第二摞只在追溯决策现场时翻。

## 一、现行文档（`docs/`）

### 产品与范围
| 文档 | 用途 |
|---|---|
| [PRODUCT_BASELINE_v3.md](PRODUCT_BASELINE_v3.md) | 产品基线：做什么、不做什么、边界在哪 |
| [PHASE_STATUS.md](PHASE_STATUS.md) | 阶段清单与完成状态（P0–P9、UI P1–P8） |
| [USER_GUIDE.md](USER_GUIDE.md) | 用户手册：每个功能的操作路径 |
| [ACCEPTANCE.md](ACCEPTANCE.md) / [ACCEPTANCE_CRITERIA.md](ACCEPTANCE_CRITERIA.md) | 验收流程与逐条验收标准 |

### 决策与已知问题（**改动前必读**）
| 文档 | 用途 |
|---|---|
| [DECISIONS.md](DECISIONS.md) | D-01…D-30 决策记录：为什么这么做、当时否掉了什么 |
| [KNOWN_ISSUES.md](KNOWN_ISSUES.md) | 已知问题、兜底行为、边界，以及自检素材与跑法 |
| [UI_DECISION_CONFLICTS.md](UI_DECISION_CONFLICTS.md) | UI 上互相打架的取舍与最终裁决 |

### 工程与流程
| 文档 | 用途 |
|---|---|
| [DEVELOPMENT_PROCESS.md](DEVELOPMENT_PROCESS.md) | 开发流程：构建、自检、提交、发布 |
| [EXECUTION_HANDBOOK.md](EXECUTION_HANDBOOK.md) | 执行手册：目录结构、命令、常见坑 |
| [LOOKLOOK_MASTER_EXECUTION.md](LOOKLOOK_MASTER_EXECUTION.md) | 总执行计划（阶段性目标与验收口径） |
| [PROGRESS.md](PROGRESS.md) | 项目快照与阶段状态（当前快照 2026-12-09） |
| [DAILY_2027-01-01.md](DAILY_2027-01-01.md) | 当日改动：修复翻译浮窗白字白底、0.4.6 发版 |
| [DAILY_2026-12-31.md](DAILY_2026-12-31.md) | 当日改动：应用内自动更新、0.4.5 发版 |
| [DAILY_2026-12-09.md](DAILY_2026-12-09.md) | 当日改动：翻译云化、钉图动作、0.4.4 发版 |
| [../CHANGELOG.md](../CHANGELOG.md) | 对外更新日志，按发布版本组织 |

### 设计与代码导读
| 文档 | 用途 |
|---|---|
| [UI_DESIGN_SYSTEM.md](UI_DESIGN_SYSTEM.md) | 自绘控制台：颜色、材质、间距、状态 |
| [UI_VISUAL_AUDIT.md](UI_VISUAL_AUDIT.md) | 视觉审计：对比度、可读性、底片明暗分层 |
| [OCR_CODE.md](OCR_CODE.md) | OCR / 选字 / 表格 / 翻译链路导读 |
| [TEXT_ANNOTATION_CODE.md](TEXT_ANNOTATION_CODE.md) | 文字标注与文本编辑链路导读 |

### 合规与来源
| 文档 | 用途 |
|---|---|
| [THIRD_PARTY.md](THIRD_PARTY.md) / [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) | 第三方组件与许可 |
| [REFERENCE_CODE_PROVENANCE.md](REFERENCE_CODE_PROVENANCE.md) | 借鉴来源与改写说明 |

## 二、归档（`docs/archive/`）

只记录「当时怎么想、当时什么数据」，**不作为现行依据**；里面出现的版本号、路径、截图编号都可能已过期。

- `DAILY_2026-12-06.md`、`DAILY_2026-12-07.md` —— 单日工程流水（12-09 的流水仍在 `docs/` 现行区，过几天再归档）
- `P1…P9_IMPLEMENTATION_REPORT.md`、`P8_RELEASE_REPORT.md`、`P9_RESOURCE_REPORT.md`、`P9-SETTINGS-PLAN.md` —— 各阶段交付报告
- `P4_OCR_SAMPLE_RESULTS.md`、`P7_OSS_SURVEY.md`、`TECH_SPIKE_REPORT.md`、`IMPLEMENTATION_AUDIT.md` —— 专项调研与审计
- `UI_P1_CLOSEOUT.md` … `UI_P8_CLOSEOUT.md` —— UI 各阶段收口

## 三、命名与写作约定

- 文件名大写英文 + 下划线；日期用 `DAILY_YYYY-MM-DD.md`。
- 新决策写进 `DECISIONS.md`（递增编号），不新建散文档；写清「背景 / 候选 / 选择 / 代价」。
- 阶段报告完成即归档，同时更新 `PHASE_STATUS.md`，避免两处说法并存。
- 文档里引用代码路径用反引号，引用别的文档用相对链接；归档文档不算现役，不必回填新版本号。
