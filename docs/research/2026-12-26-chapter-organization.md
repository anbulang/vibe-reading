# #12 章末整理的验收样例

2026-12-26 · [任务与验收条件](https://github.com/anbulang/vibe-reading/issues/12) · [产品范围](../product/mvp-v0.3.md#6-章末-ai-整理与章节脑图)

## 开始前

从 `origin/main` 的 `debcb3e` 建立 `codex/12-chapter-organization`。在 Mac 用独立临时目录运行以下命令，书库 153 项、原卡 AI 103 项、分章 20 项，共 276 项通过。

```sh
scratch="$(mktemp -d)"
swift test --package-path ios --disable-swift-testing --scratch-path "$scratch/mac"
```

- [分章](../../ios/VibeReading/Books/ChapterIndex.swift)只取 PDF 顶层目录。没有可靠目录时要沿用待核对页段，不能假定整本书是一章。
- [原卡](../../ios/VibeReading/Cards/ChapterCards.swift)已按书、页及文本范围去重，颜色和聊天同属一张卡。消息、待答状态及草稿分开保存在[会话](../../ios/VibeReading/Cards/CardConversation.swift)中。
- [副本](../../ios/VibeReading/Ink/InkAttachment.swift)和[原页笔迹](../../ios/VibeReading/Ink/InkSession.swift)各自保存。用页码或外框整页去重会漏掉同页第二组，也会误收已经擦掉的旧笔画。
- [现有授权](../../ios/VibeReading/Cards/CloudConfirmationView.swift)只覆盖原卡解释和追问。可复用服务配置和传输，不能据此发送备注、跨卡材料或手写识别文字。
- [阅读存档](../../ios/VibeReading/Storage/ReaderStore.swift)按书核对版本并原子替换。整理任务不得拿创建时的整份存档覆盖较新的卡片、草稿、笔迹或位置。

## 自制样章与核对方法

下表列出检查场景，结果与未验证项见[六项验收对照](#六项验收对照)。使用自制 PDF 和临时目录。注入本机传输，检查实际编码后的 HTTP 请求与模拟回包，不读取个人配置。

| 场景 | 操作与观察 |
|---|---|
| 八小节，三节有材料 | 第 2 节在同一处高亮并写备注，第 5 节保留问答、更正和悬而未决的追问，第 6 节只采纳一组手写。检查八个原文入口，默认只展开三节，卡和消息 ID 可回查 |
| 全章空白与补充开关 | 关闭补充仍有各节标题及原文。开启时逐条核对本章出处，剔除外章、无来源、重复及已标记内容。关闭后不得丢原卡 |
| 章界与页内定位 | 同一页的不同小节、缺失目录、重名或损坏的目标、调整分章后迟到的旧回复。核对页段、待核对提示和上一版 |
| 手写取舍 | 同页两组，原卡只收录一组。复核另一组原迹，分别试新卡、追加、忽略、擦除后再点旧建议和识别失败。重开后不得重复收录 |
| 取消与中断 | 章末往返、切书、重新打开、离线、失败重试、存储失败。核对同版去重、人工修改、旧结果、原卡和未发草稿，不创建讲解记录 |
| 请求边界 | 在未发送草稿、未采纳笔迹、其他章节和路径放不同哨兵。检查旧授权、换服务、撤权、重试与补充关闭，核对请求次数、字段、正文预算和来源编号 |

## 原卡来源的独立核对

[发送与回写](../../ios/VibeReading/Cards/CloudConversation.swift)里，读者确认发送后问题才从草稿进入消息序列。失败放弃后会清掉失败标志。只有问题本身和它对应的有效回答能说明这轮是否已有解答。不能直接使用给云端准备的最近六轮对话。

- 在第七轮之后查找第一轮问题。第一轮失败并放弃，第二轮重试成功，第三轮依据不足。只有第二轮应有有效解答。直接选段解释保留真实消息，不编造问题。
- 保留后来更正和旧说法的消息引用。一般追问不能被当作纠正。待答状态、待重试选段、离线占位、未发送的编辑文字都不能充当答案。
- 调整分章后，原回答文字可能已经包含移出页的内容。为旧答正文、引用和同卡的跨章手写分别设置哨兵。缺少当前章范围依据的旧材料仍可回原卡查看，不进入新的整理请求。

## 可导入的中文样书

[《等雨书店》](../../output/pdf/等雨书店.pdf)是专为本次核对编写的短篇。PDF 共 9 页。第一章「雨夜还书」在第 1 至 8 页，每页一节，下方点阵可分两处书写。第二章「晴天来信」只有第 9 页。两个章节都带目录和可选择的正文。这份 PDF 不含阅读记录，可分别演练空章和做过标记的章节。

在 Mac 对这份文件实际调用 `ChapterIndex`、`ChapterOutline`、`ChapterMaterials` 与 `OrganizationCloud.request`。只检查内存中的请求正文，未连接外部服务。核对步骤如下。

1. 读入空章，逐个检查 8 个小节标题在原页的位置，默认都折叠。
2. 在第 2、5、6 页分别标记「蓝章压在红章上面」「东岸的书每逢初三归还」「亮绿的布」。原处换色，确认只保留 3 张卡和 3 个展开的小节。在第 5 页加备注「借条上初三指向东岸」。
3. 给卡片放入未发送的草稿。在第 9 页另标「鹈鹕」并加独立备注，核对这些文字都没有出现在第一章的请求里。

| 第一章材料 | 关闭 AI 补充 | 开启 AI 补充 |
|---|---|---|
| 没有标记 | 不生成请求 | 8 段可定位的未标记原文 |
| 3 张卡和 1 条备注 | 3 段选文和 1 条备注 | 在左侧基础上另有 8 段未标记原文 |

每份可生成的请求都有书名、作者和章名，在请求正文中没有检出书籍哈希、卡片 ID、文件路径、测试密钥、PDF 文件头及上述排除项。这里核对的是可供模型参考的文字，补充建议数量由有依据的回包决定。

最初按 PDF 的排版行取材，8 处依据都在句中断开，如「姓名栏是空的，日期写着九月初」。修复后，在两种开启补充的情形下都能取到 8 段完整、原页可定位的文字，且不与现有选段重叠。以上数量只针对这份样书，缺少可靠依据时允许少取或跳过。

## 补充原文的相关性

本机先比较已核实小节标题和同节未标记原句的实词，优先取匹配度高、能定位的句子。匹配不足时保留靠前的备选。无法确认折行连续性时不强行拼接，单行引文可能不完整。同义改写不一定能命中。开头一句是否概括重点，仍要看原书与实际模型的表现。

用临时程序调用 Mac Debug 版 `OrganizationEvidence.make`，比较 `fa13dc2` 和 `e21e2f8`。两份合成样本均只在本机核对候选文字和原文锚点。

- 三节中英样本在场景描写后另有明确主题句。「夜间温度阈值」「叶片蒸腾」和「Water capacity」从 0/3 变为 3/3。例如「叶片蒸腾」改为选取气孔散失水分的原句，略过了第一句「窗边摆着几盆花」。
- 长样章为 64 页、8 节，每页 28 行正文，各节关键句只在该节第 7 页。每版连跑三次，均为 8 条，每次文字相同，位置全都能回查。主题句命中从 0/8 变为 8/8，候选正文合计从 312 降至 184 个 UTF-16 单位。此 Mac 构造证据的耗时中位数从 606 增至 821 毫秒，不含目录读取、识别、存档或网络。该结果只描述这两份样本。

为防止断章取义，另加两组[选文回归](../../ios/VibeReadingTests/Cloud/OrganizationCloudTests.swift)。例如「不能断言（仅凭水位）」所在行已标记时，不能把下一行「水箱容量未达标」当作独立事实。若跨行候选的上下行相距过远，先尝试同分且能核对的单行句。`1d2d7b1` 修复后重新检查上述三份样章，原文定位与主题句命中数不变。

## 本机分组实测

在 `e5ceb9b` 的 Mac Debug 代码上，用临时程序直接调用 `ChapterInk.candidates`。自制 612 × 800 点的画布，每笔由 6 个采样点组成，笔迹组间隔 58 × 64 点，每组 8 至 40 笔。每种先预热一次，再跑三次，逐次核对分组数、笔画数、每份副本的有效性与组标识稳定性。

| 总笔画 | 预期与实际组数 | 三次耗时（毫秒） | 中位数（毫秒） |
|---:|---:|---:|---:|
| 96 | 12 | 3、3、3 | 3 |
| 960 | 60 | 29、29、29 | 29 |
| 1,920 | 120 | 59、61、61 | 61 |
| 3,200 | 80 | 97、98、103 | 98 |

首次临时程序缺少包标识，PencilKit 在初始化时退出。给测量程序单独设置测试包标识后重跑，保留所有断言，应用代码不变。以上仅是此 Mac 上规则分布样本的分组和副本生成耗时，未包括 Vision 文字识别、存档和界面。实际手写形态、准确率和 iPad 耗时待单独核对。

## 八小节联合测试

[ChapterOrganizationJourneyTests.testEightSectionRoundTrip](../../ios/VibeReadingTests/Cloud/ChapterOrganizationJourneyTests.swift) 在测试临时目录用 Core Text 生成九页可选文的 PDF，经书库导入后手动把第 9 页拆成第二章。这个自动化样本名为 Bookshop，与上面可导入的中文样书分别核对。使用实际的 PDFKit 定位、原卡会话、PencilKit 笔画与两份本机存档。文字识别结果和服务回包使用测试数据，章末事件由页码和滚动方向驱动。

1. **空章与原卡。** 第一章八节全部折叠。第 2 节同一处换色、加备注，第 5 节经原卡发送流程写入两个问题、两条回答和一个未解追问。其中第二条回答明确更正上一条，另有未发送草稿。只开启原卡权限时，两次到达章末均未请求。开启章末权限并回到同一章末也未补发。
2. **同页只收录一组。** 第 6 页的两笔相隔 170 点，识别出两组候选。只修正并收录其中一组为「绿色书签」，随后关闭原卡权限。新版默认展开第 2、5、6 节，回查到三张原卡、五条原消息和一份手写副本。重建书库、阅读存档、授权对象与调度器后，原页笔迹字节未变，仅未采纳组仍列为候选。
3. **检查实际请求。** 解码四份 `URLRequest.httpBody` 的用户 JSON。每份均有正确书目、章名和九条个人材料来源，分别是两段选文、一条备注、三个问题、两个回答和一条已核对的手写文字。核对回答与问题、更正与旧答的编号关系。未检出另一章的原文和备注、未发送草稿、未采纳组、被修正的原识别文字、原墨迹和副本数据、保留正文、书库路径标记、内部标识或测试密钥。
4. **检查回包和回看。** 开启补充时再提供八段本章原文，受控回包返回三条整理和一条补充。核对第 1 节补充对应的原句和 PDF 位置。关掉补充后隐藏该建议，之后三份请求只提供有材料的三节，不再提供未标记段落。恢复后核对上一版存档的八个标题、三张原卡和补充出处。关闭补充时，界面仍应隐藏未采纳建议。人工标题、阅读位置、草稿和外章备注均保留。

| 操作 | 累计交给本机传输的章末请求 | 核对结果 |
|---|---:|---|
| 只允许原卡对话，之后单独授权章末并往返 | 0 | 空章与有原卡的章节均有本机版 |
| 采纳手写后连续两次到达章末 | 1 | 同一版只发一次，返回有出处的结果 |
| 关闭补充，随后再到章末并模拟离线 | 2 | 切换开关当下未发，新版失败后可重试 |
| 手动重试期间撤销章末权限并重新开启 | 3 | 回包未写入，上一版仍可用 |
| 重建后往返，再连续点两次重试，成功后再次重建并往返 | 4 | 自动补发为零，手动重试合并为一次，最新版保留三条整理 |

## 六项验收对照

下表按 [#12](https://github.com/anbulang/vibe-reading/issues/12) 原顺序记录本地证据，未改 GitHub 勾选状态。iOS 会话与界面列均只核对编译产物。二维脑图、讲解和反馈分别属于 #13、#14、#15。

| 条件 | Mac 已运行 | iOS 仅编译 | 未验证 |
|---|---|---|---|
| 1. 全章个人材料与原卡 | 联合测试及[原卡投影](../../ios/VibeReadingTests/Cloud/ChapterMaterialsTests.swift)检查去重、原话、更正、未解问题与草稿排除 | [回原卡与保持会话](../../ios/VibeReadingTests/OrganizationReviewTests.swift) | 真机从材料返回原卡、继续追问 |
| 2. 每节原文与不确定范围 | 联合测试核对八节入口和三节展开，原卡投影另测同页多节、重名、缺页和失效位置 | [定位与只读预览](../../ios/VibeReadingTests/OrganizationReviewTests.swift) | 实际 PDF 版式、页面滚动及定位提示 |
| 3. 来源区分与可选补充 | [请求及回包](../../ios/VibeReadingTests/Cloud/OrganizationCloudTests.swift)和[采纳](../../ios/VibeReadingTests/Cloud/OrganizationAdoptionTests.swift)覆盖空章、开关、无效或重复依据、采纳后保留 | [开关、示例整理及原书依据](../../ios/VibeReadingUITests/OrganizationUITests.swift) | 界面区分是否清楚、真实模型选择的重点和表述是否准确 |
| 4. 本机手写建议 | [合成笔迹](../../ios/VibeReadingTests/Chapters/ChapterInkTests.swift)与采纳测试核对生成、追加、忽略、擦除、重复和过期，未采纳文字未入请求 | [采纳、忽略与失效建议](../../ios/VibeReadingTests/OrganizationReviewTests.swift) | 实笔分组和 Vision 准确率，后续脑图及反馈的排除行为 |
| 5. 进度、往返、保留与重试 | [调度](../../ios/VibeReadingTests/Cloud/OrganizationCoordinatorTests.swift)与[章节存档](../../ios/VibeReadingTests/Library/OrganizationStoreTests.swift)覆盖跨章、分章变更、切书、写入失败、旧版及重试。联合测试另查人工标题和阅读位置 | [恢复与跳页](../../ios/VibeReadingTests/OrganizationSessionTests.swift)、阅读页提示与主动进入输出 | 真机滚动和缩放、没有意外跳转、讲解记录共存 |
| 6. 独立授权与有界发送 | [权限](../../ios/VibeReadingTests/Cloud/CloudSettingsTests.swift)、请求和调度测试覆盖旧授权、换服务、撤权、正文预算、超长不分批及识别失败后其余材料仍可整理 | 两项授权独立和受控回包的界面路径 | 真机钥匙串、真实服务的接收、响应和断网恢复 |

## 本次验证命令与结果

2026-12-26 在仓库根目录使用同一个临时构建目录。首次定向运行通过，补充检查书名、小节范围和授权前已有的个人材料后复跑也通过。以下命令可在新的临时目录复现。

```sh
scratch="$(mktemp -d)"
swift test --package-path ios --disable-swift-testing --scratch-path "$scratch/mac" --filter ChapterOrganizationJourneyTests
swift test --package-path ios --disable-swift-testing --scratch-path "$scratch/mac"
swift test --package-path ios --disable-swift-testing --scratch-path "$scratch/mac" -c release
xcodegen generate --spec ios/project.yml
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath "$scratch/ios" -jobs 2 \
  CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO build-for-testing
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$scratch/ios" -jobs 2 \
  CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO build
```

Mac Debug 和 Release 各通过 414 项，书库 170、云端逻辑 214、分章 30，均为 0 失败。通用 iOS 无签名 Debug 测试构建和 Release 构建成功，均提示因未依赖 AppIntents 而跳过元数据提取。用 `nm` 和 `swift-demangle` 在 Debug 产物中核对到 691 个单元与集成测试方法及 83 个界面测试方法，包含上述联合测试、11 个章末会话与预览方法及 3 个章末界面方法。iOS 方法未执行，不能与 Mac 通过数相加。

## 尚需单独验证

真机阅读进度、手写分组和识别效果、点回原文与原卡、布局与辅助功能，以及真实模型的响应质量，均需另行验证。Mac 逻辑测试和通用 iOS 构建不能替代它们。
