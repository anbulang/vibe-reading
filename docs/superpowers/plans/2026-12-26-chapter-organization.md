# 章末整理与重点补充 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 完成 [#12](https://github.com/anbulang/vibe-reading/issues/12) 的章节材料、独立授权、可核查建议及「输出」预览。

**Architecture:** 以书、章节范围和原卡为准，在本机解析目录并投影个人材料。独立的章节存档保留可用结果与人工修改，单次有界的云请求只增强可追溯的节点。阅读会话负责触发、核对版本和呈现，复用现有配置、PDF 定位与笔迹副本。

**Tech Stack:** iPadOS 18、Swift 6、PDFKit、PencilKit、Vision、SwiftUI、XCTest、SwiftPM、XcodeGen。

**Spec:** [已确认设计与方案 A](../specs/2026-12-26-chapter-organization-design.md) · [自制样章](../../research/2026-12-26-chapter-organization.md)

## Global Constraints

- 使用独立工作树 `codex/12-chapter-organization`。各任务由不同代理实施，先核对规格，再审查代码质量。修复后复审，通过才做下一项。
- 复用原卡，保存原墨迹。未发送草稿与未采纳笔迹不进入材料、反馈或请求。设置与授权分开，不能用原卡授权启动章末联网。
- 单一材料版本只自动发送一次。开启设置不发、不补发。重试前检查接收方与当前来源。不请求全书、不自动拆章上传，不发送图片、路径或内部标识。
- 阅读页无底部按钮条。查看材料不开始讲解。#13、#14 保留二维画布与讲解工作区。
- 仅在 Mac 使用自制 PDF、临时目录和注入传输。禁止模拟器，不占用 iPad，不用个人数据或实际服务。以下路径以仓库根为起点，源文件简写相对 `ios/VibeReading/`，测试简写相对 `ios/VibeReadingTests/`。

## Review Focus

1. 同页不同节、章首引言、重名标题不能错配卡片或捏造精确位置，见任务 1。
2. 放弃重试后失败标志已清，原问题仍在。分章移出的旧答或副本不得外发，见任务 1 和 4。
3. 同页旧副本、增写和擦除之后的过期建议不能入卡，见任务 2 和 6。
4. 撤权后再次开启、更换模型或网络恢复不能接受旧回包，也不能自动补发，见任务 4 和 5。
5. 章末往返、切书删除、拆章后迟到的结果不能覆盖新版本或重建目录，见任务 3 和 5。

## 验证命令

每项按名称替换过滤器先红后绿。实现前核对失败确由缺少行为造成。新增测试放入已有 Mac 测试目标；仅 UI 或会话依赖的用例随 iOS 目标编译，不能算运行通过。

```sh
scratch="$(mktemp -d)"
swift test --package-path ios --disable-swift-testing --scratch-path "$scratch/mac" --filter "$suite"
xcodegen generate --spec ios/project.yml
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath "$scratch/ios" -jobs 2 \
  CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO build-for-testing
```

### Task 1 · 原书小节和原卡材料

**Files**　新增 `Organization/ChapterOutline.swift`、`Organization/ChapterMaterials.swift`、`Cloud/ChapterMaterialsTests.swift` 与测试样章。沿用 `Books/ChapterIndex.swift`、`Reader/TextAnchor.swift`、`Cards/CloudConversation.swift`。

**Interfaces**　`ChapterOutline.read(book: Book, chapter: Chapter) throws -> ChapterOutline`、`ChapterMaterials.make(outline: ChapterOutline, cards: ChapterCards) -> ChapterMaterials`。按节给出稳定来源、标题、原文范围、默认展开状态、原卡与消息 ID、未解和更正依据。为存档提供可编码的轻量结构，不复制整卡、整章或草稿。

- [x] 编写 `testEightSectionsAndThreePersonalBranches`，断言 `XCTAssertEqual(result.sections.count, 8)`、`XCTAssertEqual(result.sections.filter(\.expanded).count, 3)`。覆盖零标记、页内两节、子目录、引言、章界不明、同一高亮只一次、跨章副本、第七轮和失败后放弃。
- [x] 运行 `--filter ChapterMaterialsTests`，确认缺少小节解析与材料投影。
- [x] 在本章独立 PDF 文档核对书、页及锚点，优先目录，再用可核实的编号标题。无法定位时保留带范围的待核对分支。基于原卡消息序列逐问关联有效解答，保留未答和明确更正，不把普通追问当纠正。
- [x] 重跑同组，要求 0 失败并核对所有入口。只提交本任务文件，提交主题为 `feat: 按小节定位原文并聚合原卡材料`。

### Task 2 · 本机笔迹建议与已采纳副本

**Files**　新增 `Organization/ChapterInk.swift`、`Organization/InkRecognition.swift`、`Chapters/ChapterInkTests.swift`，按需改 `Ink/InkAttachment.swift`。复用 `Ink/StrokeSelection.swift`。

**Interfaces**　`ChapterInk.candidates(page: PageKey, ink: InkPage, cards: ChapterCards, ignored: Set<String>) throws -> [InkCandidate]` 和 `InkRecognition.recognize(_ copy: InkAttachment) async throws -> String?`。候选是页、版本、笔画身份与可核对副本。已采纳副本可附可选识别文字，旧记录默认无文字。

- [x] `testOnlyUncollectedGroupRemains` 先断言 `XCTAssertEqual(candidates.count, 1)`，再测试忽略、相邻增写、缩放重载、副本已提取、擦除、旧候选失效和识别失败。
- [x] 运行 `--filter ChapterInkTests`，确认缺少分组与排除规则。
- [x] 使用同页当前可见笔画及页面几何，对已提取的笔画逐一排除，再聚合独立笔迹组。提供采纳前重新验证。只渲染所选副本给设备文字识别，未识别保留原迹，不阻塞本章。
- [x] 重跑同组，0 失败后提交 `feat: 在本机核对尚未收录的手写笔迹`。

### Task 3 · 按书保存整理版本

**Files**　新增 `Organization/OrganizationArchive.swift`、`Organization/OrganizationStore.swift` 和 `Library/OrganizationStoreTests.swift`，复用 `Books/BookLibrary.swift` 与 `Storage/AtomicFiles.swift`。

**Interfaces**　`BookLibrary.organizationArchive(for bookID: String) throws -> OrganizationArchive`、`BookLibrary.saveOrganization(_ archive: OrganizationArchive, for book: Book) throws`。章节记录含本地结构、AI 条目与来源、最新和上一可用版、任务与材料版本、人工调整和已忽略笔迹标识。管理任务时核对书、章、材料、请求 ID。

- [x] `testOldAttemptCannotReplaceEditedVersion` 中核对 `XCTAssertEqual(reloaded, expected)`。覆盖无旧文件、写入失败、并发旧版、进程中断、章节修订、同名拆合、删除后迟到、路径链接、读者存档与讲解样本字节不变。
- [x] 运行 `--filter OrganizationStoreTests` 确认缺口。
- [x] 在书目录独立文件中原子提交，在书库 actor 内核对源文件与磁盘版本。保留当前可用版、上一版与可回查旧章界，不用旧快照回写原卡或讲解。按可靠来源保留手动标题与折叠。
- [x] 重跑同组，0 失败后提交 `feat: 独立保存章节整理结果及人工调整`。

### Task 4 · 章末授权、有限文字和可核对回包

**Files**　改 `Cards/CloudSettings.swift`、按需共享 `Cards/CloudChat.swift` 或 `Cards/ChapterRetrieval.swift` 的通用方法，新增 `Organization/OrganizationCloud.swift`、`Organization/OrganizationEvidence.swift`、`Cloud/OrganizationCloudTests.swift`。

**Interfaces**　`CloudSettings.organizationAuthorization: CloudAuthorization?`、`enableOrganization() throws`、`disableOrganization() throws`、`sendOrganization(_:authorization:beforeSend:)`。输入由 `OrganizationEvidence` 从当前书、已核验章节、材料、原卡、补充开关及服务构造。输出使用任务 3 的 AI 条目，关联本地编号映射后的真实来源。

- [x] `testChatConsentNeverEnablesOrganization` 断言 `XCTAssertNil(settings.organizationAuthorization)`。在注入传输核对同一短章、其他章节、超过预算、旧范围对话、未收录笔迹与本地路径哨兵，断言 `XCTAssertFalse(body.contains(secretMarker))`。覆盖开关、无依据编号、跨节回复、换密钥、撤权、偏好写入失败与重开。
- [x] 运行 `--filter OrganizationCloudTests`，确认缺少独立授权和请求构造。
- [x] 默认关闭，旧数据解码兼容。两个授权独立，换配置或删除密钥撤销两者。发送前再查当前授权、配对状态和来源。一次请求按总文字预算选取，超出说明范围，不分页轮发。按已发出处编号校验整理与补充，拒绝模型臆造的出处。
- [x] 重跑同组及已有 `CloudSettingsTests` 和 `CloudChatTests`。0 失败后提交 `feat: 单独授权章末 AI 并核对每条建议的原文`。
- [x] 在[中文样书](../../research/2026-12-26-chapter-organization.md#可导入的中文样书)上复现 PDF 折行截断，补齐同节连续文字、已标记边界和精确定位的回归。

### Task 5 · 章节任务、版次与阅读会话

**Files**　新增 `Organization/OrganizationCoordinator.swift`、`App/ReaderSession+Organization.swift`、`Cloud/OrganizationCoordinatorTests.swift`、`OrganizationSessionTests.swift`，改 `App/ReaderSession.swift`、`Reader/ReaderController.swift`。

**Interfaces**　`ReaderSession.organize(_ chapter: Chapter, manual: Bool)`、可观察的进行中、待更新、就绪、部分完成及失败状态。使用任务 1 至 4 的结构和传输。章节任务要能在非当前页完成，提供人工重整和过期重试。

- [x] `testRevisitAndRestartIssueOnlyOneAutomaticRequest` 断言 `XCTAssertEqual(requestCount, 1)`。覆盖本地先就绪、原卡草稿滚动不变版、下一章、改卡、改分章、离线、中断、旧结果保留、撤权和切书删除。会话用例覆盖恢复位置与原文定位不触发。
- [x] 运行 `--filter OrganizationCoordinatorTests`，确认缺少调度行为。
- [x] 把真实章末事件接入可测试调度。保留同一材料版本的自动处理记录，发出前持久化，并在发送与回写前重查有效性。PDF 与识别在非 UI 线程进行，独立候选不参与云端输入。用户重试需显式触发。
- [x] 重跑同组并运行通用 iOS 测试构建。0 失败且 `TEST BUILD SUCCEEDED` 后提交 `feat: 章末按版本去重并支持中断后重试`。

### Task 6 · 输出预览、采纳与阅读提示

**Files**　新增 `App/OrganizationOutput.swift`、`App/OrganizationReview.swift`、`App/ReaderSession+OrganizationReview.swift`、`OrganizationReviewTests.swift`、`ios/VibeReadingUITests/OrganizationUITests.swift`。改 `App/ReaderScreen.swift`、`App/LibraryView.swift`、`App/ReaderSettingsView.swift`、`Cards/CloudConfirmationView.swift`、`Cards/ChapterCards.swift` 和任务 5 会话入口。必要时复用 `Cards/AttachmentEditor.swift` 及独立 DEBUG 样书。

**Interfaces**　从书库或正在阅读的章节导航至 `OrganizationOutput`，按书和来源回到原文或原卡。调用会话核对手写与 AI 建议，写入原有卡集合；本地修改仅保存到所属章节。

- [x] `testStaleInkCannotBeAdopted` 断言 `XCTAssertEqual(session.record.cards, before)`，另测同章追加、新卡、忽略、补充采纳不重复、关闭建议与人工标题保留。UI 用例检查「输出」、授权独立、阅读不跳转及来源导航。
- [x] 先做通用测试构建核对会话接口缺口。仅将能在 Mac 独立复现的行为判作运行测试，UI 另记。
- [x] 右侧轻提示不影响笔和聊天。输出按原书、个人原话、AI 整理和补充分区，可改标题、折叠、重试并查看上一版。核对新旧来源后采纳，未成功不得清掉建议。设置明确列出接收方和范围，补充开关与两项联网权限独立。
- [x] 构建应用和测试包，静态核对窄宽布局与返回路径，用 Mac 核对原卡草稿未重置。iPad 布局、手势及跳回原卡仍需真机验证。编译通过后提交 `feat: 从输出回看材料并核对手写与补充`。

### Task 7 · 联合样章与交接

**Files**　新增 `Cloud/ChapterOrganizationJourneyTests.swift`，更新 `README.md`、`PROJECT_STATUS.md`、[验收记录](../../research/2026-12-26-chapter-organization.md)、本计划及必要的产品说明。

- [x] 用真实的本地 PDF、原卡、独立存档与受控传输串联 `testEightSectionRoundTrip`，检查八节、三节个人材料、切换补充、往返翻页后的请求次数、旧版和原文锚点。针对任何缺口先复现再修复。
- [x] 不带过滤运行全部 Mac 测试，再用 `-c release` 复跑。核对所有 XCTest 套件计数与失败数。执行通用 iOS 测试构建，再将命令改为 `-configuration Release` 和 `build`，要求 `BUILD SUCCEEDED`。
- [ ] 逐条映射验收条件。用 `git diff --check debcb3e` 和相对链接检查文档，完整分支独立复审，修复后重验。交接记录区分已执行、仅编译和待真机／实际服务。按路径提交 `test: 验证八小节章末整理并更新交接`。
