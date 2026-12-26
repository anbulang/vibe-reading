# #13 章内卡片脑图的验收记录

[任务与验收条件](https://github.com/anbulang/vibe-reading/issues/13) · [现行规格](../product/mvp-v0.3.md#5-真正的二维卡片脑图) · [视觉基线](../design/2026-11-10/revision-v0.3/README.md)

## 起点

2026-12-26 从合入 [PR #22](https://github.com/anbulang/vibe-reading/pull/22) 的 `origin/main`（`a0438c5`）建立独立工作树和 `codex/13-chapter-mind-map` 分支。下列命令使用临时目录和自制数据。

```sh
scratch="$(mktemp -d)"
swift test --package-path ios --disable-swift-testing --scratch-path "$scratch/mac" --jobs 3
swift test --package-path ios -c release --disable-swift-testing --scratch-path "$scratch/mac" --jobs 3
```

起点在 Mac 上 Debug、Release 各通过 432 项，逐名比对一致。每套含书库 170 项、云端逻辑 230 项和分章 32 项。只验证既有行为。未运行模拟器、配对 iPad 或真实服务。

- [原卡](../../ios/VibeReading/Cards/ChapterCards.swift)以 UUID 区分，同一句话的两个位置可分别成卡。[小节索引](../../ios/VibeReading/Organization/ChapterMaterials.swift)只存引用。核对时应比较书、页、完整选段范围以及卡片 ID。
- [章节预览](../../ios/VibeReading/Organization/OrganizationCatalog.swift)对最新版重读原卡，上一版按仍可核对的来源筛选。不能用最新版的全量卡片替代旧版索引。
- [章末整理](../../ios/VibeReading/Organization/OrganizationCloud.swift)的摘要限同节，补充限单节原文。跨分支关系要分别核对两端，不能放宽原有摘要的来源检查。
- [章末输入](../../ios/VibeReading/Organization/OrganizationInput.swift)与[存档](../../ios/VibeReading/Organization/OrganizationStore.swift)各有版本。挪动卡片、接受建议或调整视图不应改变发给服务的内容或触发发送。

## 场景与判断方法

沿用[《等雨书店》](../../output/pdf/等雨书店.pdf)和[八小节样例](2026-12-26-chapter-organization.md#八小节联合测试)。下面列的是核对目标，实际结果另记。

| 场景 | 核对方法 |
|---|---|
| 八节三处个人材料 | 比对小节顺序、父子关系、全章原文入口、混排卡片和收起后的数量。无个人材料、关闭补充时也能看全章 |
| 同词与跨页 | 从两张同词卡分别跳回不同原文位置。核对跨页手写副本、更新后的彩色笔迹和已删卡。撤销删除后原卡仍只有一张 |
| 多轮问答 | 核对问题、解答、更正和无答复追问的编号。卡面不铺开长对话，草稿和未收录笔迹不进入脑图 |
| AI 建议 | 使用受控回包检查依据、方向、修订、拒绝、部分可用、跨章和失效来源。核对实际请求没有新增个人材料 |
| 布局与重开 | 从全景放大、移动、折叠、改组、改标题后重新读取。变更材料或重新整理，再比对身份、位置、原文和人工决定 |
| 异常和只读 | 模拟迟到回复、旧版本、同名书、重导和写入失败。确认不串书、不覆盖新资料、不把失败报告为已保存 |
