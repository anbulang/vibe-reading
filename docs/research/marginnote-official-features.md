# MarginNote 官方功能研究：为 AI 阅读 App 提供参考

研究日期：2026-11-08。本文使用官网功能页及开发者填写的 App Store 描述；这些属于官方产品声明，并非本轮逐项操作验证，也不能证明内部代码结构或学习效果。

## 版本边界

本次本机分析对象由主任务确认是 **MarginNote 3.7.25**。直接打开当前官网和 App Store 后，公开产品均为 **MarginNote 5**；原 MN4 的商店链接沿用同一应用 ID，并跳转到 MN5。搜索结果中仍可见 MN4 文案，因此不宜以搜索摘要确定最新版。商店版本历史已列出 5.0.0、5.0.1；本文不把网页相对发布时间换算为精确发布日期。[官网](https://www.marginnote.com/en/index.html) · [当前商店页](https://apps.apple.com/us/app/marginnote-5-ai-notes-mindmap/id1531657269?platform=mac)

| 功能或机制 | 可确认的版本边界 | 本轮证据性质 |
|---|---|---|
| PDF/EPUB、摘录、导图、大纲、复习卡 | MN3 已有 | MN3 开发者描述；不等于本机每个入口均验证 |
| Title Link 标题链接 | 官网标明自 3.6.4 引入 | 官方机制说明 |
| Extended Note 扩展笔记 | 4.0 起，官网明确 MN3 没有 | 官方版本说明 |
| 内置 MarginNote AI | 4.2 起 | 官方版本说明；不能归入本机 MN3 |
| 场景模板、整卡手写、CLI 连接 | MN5 新增 | 当前官网及商店更新说明 |

版本来源：[MN3 商店](https://apps.apple.com/us/app/marginnote-3/id1348317163) · [Title Link](https://www.marginnote.com/en/features/title-link/index.html) · [扩展笔记](https://www.marginnote.com/en/features/extended-note/index.html) · [AI](https://www.marginnote.com/en/features/ai/index.html) · [MN5 模板](https://www.marginnote.com/en/features/templates/index.html)。

## 主要功能拆解

| 模块 | 官方描述的能力 | 它解决的任务 |
|---|---|---|
| 阅读与资料管理 | MN3 支持 PDF/EPUB、文档/学习阅读模式、多文档标签与分屏、分类。当前版增加或扩展视频音频、Zotero/云盘/外部文件夹入口、在线 Office 转 PDF。 | 围绕一个学习主题汇集材料，而不局限于一本书。 |
| 摘录与注释 | 文本与区域摘录、扫描页 OCR、文字及手写笔记；摘录关联原文位置。 | 把值得保留的片段从正文中提出，同时留下核查入口。 |
| 学习集与结构 | 卡片进入导图，可分组、合并、链接；大纲是结构化文字视图。MN3 已支持按文档目录组织摘录。 | 将作者的章节顺序重新整理为自己的问题或知识结构。 |
| 跨书关联 | Title Link 用卡片标题匹配新文档中的词语，展示旧笔记。 | 让以前的阅读进入当前上下文。 |
| 回顾与记忆 | MN3 已有挖空、图像遮挡与 Anki 导出；当前版提供原位遮挡回忆和 FSRS 间隔复习。 | 对“是否理解、是否记得”进行主动检查。 |
| 写作空间 | MN4 的扩展笔记提供正文内、页边、折叠三种空间；当前版还包含独立手写本、多层手写和卡片手写。 | 容纳推导、草稿、解释，而非只标记现成文字。 |
| 数据延续 | iCloud 同步、导出与备份；当前版有同步中心和四类自动备份位置。 | 跨设备继续阅读，并保留可恢复的历史数据。 |

表格依据：[MN3 功能描述](https://apps.apple.com/us/app/marginnote-3/id1348317163)、[当前版描述](https://apps.apple.com/us/app/marginnote-5-ai-notes-mindmap/id1531657269?platform=mac)、[功能总览](https://www.marginnote.com/en/features/index.html)、[卡片机制](https://www.marginnote.com/en/features/card-axis/index.html)、[备份说明](https://www.marginnote.com/en/features/sync-backup/index.html)。各代、各平台能力不可直接视为完全相同。

## 三个值得理解的产品机制

**一份摘录，多个使用场景。** 官网将卡片描述为正文摘录、导图节点、复习材料共用的对象；来源位置、读者注释、标题和复习状态围绕它展开。由摘录创建的卡片可以返回原文；手工或 AI 创建的卡片是否有来源取决于创建方式。因此“每张卡都有可靠引文”不是可成立的泛化结论。这里能够借鉴的是统一身份和来源追踪，不能据此声称已验证其数据库实现。[卡片机制](https://www.marginnote.com/en/features/card-axis/index.html)

**旧笔记在新阅读中出现。** Title Link 把标题当作关键词，支持多个别名，跨笔记本匹配后可打开旧卡片。官方说明这是本地词典匹配，不依赖云端 AI。适合借鉴的原则是：已有可靠关联先用确定性方法实现；AI 可补充语义相关性，但应让读者看懂推荐理由。[Title Link](https://www.marginnote.com/en/features/title-link/index.html)

**按任务逐步呈现工具。** MN5 的模板可配置模式、工具和菜单，标准模板分为摘录、手写、整理、回忆；另有练题、词汇阅读样例。官网明确将这一设计用于缓解“功能多、不知从何开始”的问题。这支持我们研究渐进呈现，但不是“模板一定降低学习成本”的实测结论。[场景模板](https://www.marginnote.com/en/features/templates/index.html)

## AI 已经做到什么

官方列出的 AI 能力包括选段提问、侧栏引导对话、拆书、补目录、摘录生成测验、卡片标题改写、导图重组、复杂内容 OCR 和回忆提示。AI 结果可被编辑、接受或拒绝，并可转成卡片或导图结构。内置 Agent 使用 MarginNote 积分，并有 Max 权益要求；它不使用用户自定义 API。端侧提示是否可用取决于系统、设备、地区与模型就绪状态，不能泛称所有设备均支持离线 AI。[AI 官方说明](https://www.marginnote.com/en/features/ai/index.html)

当前商店说明在线 AI 会把任务文本或图像交给相应服务提供方；外部 AI 单独计费。具体可用模型、地区和套餐需以应用当时显示为准。本文不把固定模型名或当前价格当作产品设计前提。[当前商店页](https://apps.apple.com/us/app/marginnote-5-ai-notes-mindmap/id1531657269?platform=mac)

## 同步、导出与信任

当前官方区分同步和备份：CloudKit 用于设备间状态延续；本地、WebDAV、百度网盘、Google Drive 用于备份。完整导出可选择是否包含原始文档；只导出数据库不等于保存了书籍。MN5 同步中心分别展示笔记与原始文档的进度，原文尚未下载时仍可使用已到达的笔记。[同步与备份](https://www.marginnote.com/en/features/sync-backup/index.html)

MN3 官方列出 Anki、导图/大纲工具及 PDF 等出口；当前版说明包含导图 PDF 导出。不同格式能否完整保留源位置、手写、关系和复习状态，公开描述不足以证明，需后续用样例导出验证。[MN3 商店](https://apps.apple.com/us/app/marginnote-3/id1348317163) · [MN5 商店](https://apps.apple.com/us/app/marginnote-5-ai-notes-mindmap/id1531657269?platform=mac)

## 对我们产品的启发（设计判断，待验证）

1. **先借鉴来源和内容对象，再决定界面。** 同一段内容可以用于解释、个人感想、跨书对照和回顾，不必要求读者一开始就创建导图。
2. **保留完整阅读的价值。** 文学更需要人物、语境和感受；技术书可能需要例子与推导；育儿教育可能需要把观点转成生活情境；历史文化可能需要时间、人物和多种解释。此处是待用户研究验证的假设，不是 MarginNote 已验证的使用结论。
3. **AI 在遇到困难时介入。** 从当前选段解释、指向书内证据、记下尚未解决的问题开始。自动生成大量笔记和卡片应当可选，避免让整理取代阅读。
4. **回顾可以有不同强度。** 重要概念可进入间隔复习；故事、观点和感想可以在继续阅读或遇到相关内容时温和重现。

官方案例库包含多教材整合、按问题汇总答案、两遍阅读和不进入间隔复习队列的回忆方法。不过官网也明确未做对照研究，案例不能证明多数用户的习惯或记忆效果。[工作流案例及其限制](https://www.marginnote.com/en/workflows/index.html)

## 仍待验证

- 本机 MN3.7.25 的实际摘录、导图、原文跳转和复习流程；不能用新版网页替代操作证据。
- 新版 EPUB 长篇连续阅读、排版、跨章节定位体验，以及同一锚点跨格式导出后的保真程度。
- AI 的回答正确率、引文粒度、长书覆盖、剧透控制及失败处理；官网功能宣称无法回答这些质量问题。
- 普通文学和生活阅读者是否愿意维护卡片与导图；需要独立访谈或小型原型验证。
