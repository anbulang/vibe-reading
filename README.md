# Vibe Reading

面向新手的 AI 阅读 App：阅读完整章节，通过标记、选段解释和手写形成理解，再到独立的「输出」空间用自己的话讲清楚。

首发平台为 **iPad App**，优先验证手写笔体验。已完成第一阶段阅读原型的技术选型、静态预览和开发计划，尚无 App 工程。

## 第一阶段 · iPad 阅读原型

[六张预览](docs/design/2026-12-15/ipad-reader-p1/README.md) · [Apple Pencil 操作图](docs/design/2026-12-15/ipad-reader-p1/Vibe-Reading-Apple-Pencil-Guide.pdf) · [技术选型](docs/superpowers/specs/2026-12-15-ipad-reader-prototype-design.md) · [开发计划](docs/superpowers/plans/2026-12-15-ipad-reader-prototype.md) · [真机走查](docs/superpowers/plans/2026-12-15-ipad-reader-field-check.md)

首轮用一份本地 PDF 验证完整章节、原页书写、同卡模拟解释、手写提取和重开恢复。重点验证 Apple Pencil 第二代的压感、倾斜、双击与一次落笔选文后滑选。真实 AI、脑图和「输出」继续按产品规格分阶段推进。

## 从这里开始

- [项目状态与下一步](PROJECT_STATUS.md)：唯一的日常进度与交接入口。
- [现行产品规格 v0.3](docs/product/mvp-v0.3.md)：功能、状态、来源与验收约束。
- [现行设计稿](docs/design/2026-11-10/revision-v0.3/README.md)：统一卡片、展开聊天、左脑图右写字板。
- [会话图片与文件索引](docs/conversation-assets.md)：历次产物与当前可用路径。
- [MarginNote 拆解](docs/research/marginnote-product-teardown.md)：参考依据。

## 协作方式

使用 Superpowers 按「明确问题与设计 → 制定实施计划 → 实现与测试 → 审查与验证」推进。工作规则见 [AGENTS.md](AGENTS.md)，Claude Code 从 [CLAUDE.md](CLAUDE.md) 进入同一套规则。

不重复创建另一套产品规格或进度看板。未来经确认的新设计放在 `docs/superpowers/specs/`，可执行计划放在 `docs/superpowers/plans/`；尚未确定技术方案的里程碑不冒充实施计划。
