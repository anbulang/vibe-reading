# 章节卡片脑图 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 完成 [#13](https://github.com/anbulang/vibe-reading/issues/13) 的二维章节脑图、原卡与证据核对、布局调整和重开恢复。

**Architecture:** 从 #12 的章节快照和实时原卡生成可独立测试的结构与布局。章末回包只增加有依据的关系。人工调整按本书本章保存，由同一份数据驱动画布和大纲。

**Tech Stack:** iPadOS 18、Swift 6、SwiftUI、UIKit、PDFKit、PencilKit、SwiftPM、XCTest、XcodeGen。

**Spec:** [设计与取舍](../specs/2026-12-26-chapter-mind-map-design.md) · [验收记录](../../research/2026-12-26-chapter-mind-map.md)

## Global Constraints

- 工作树使用 `codex/13-chapter-mind-map`，逐项交给不同代理。每项确认测试失败原因、最小实现、复测、自审、按路径提交，随后独立核对规格和代码质量。修复须复审。
- 复用原卡 UUID、章节来源、笔迹副本及 #12 独立授权。原话、我的内容、AI 提炼和补充分开。未采纳笔迹与未发送草稿不入图。版本和请求内容不因改布局变化。
- 只在「输出」操作。保留阅读、材料预览与手写核对，不加底栏，不启动讲解、录制或反馈。讲解工作区归 #14。
- 不占用 iPad，不启动或创建模拟器。不使用真实书库、密钥或服务。Mac 只在独立目录测试，iOS 仅做通用目标的无签名构建。
- 源文件简写以 `ios/VibeReading/` 为根，测试简写以 `ios/VibeReadingTests/` 为根。新建的逻辑文件放在 `Organization/`，界面和会话桥接放在 `App/`，由现有目标自动收录。

## Review Focus

1. 回包里一处引文既是摘要依据又参与关系，不能互相吃掉或绕过同节限制。任务 1。
2. 同一输入连续两次增强、卡片删后重划与撤销，不能凭版号、题目或页码套用旧关系。任务 2、3。
3. 折叠空父节、长章层级、放大后移组，不能留下不可达卡或悬空线。任务 2、4、6。
4. 换书、同名重导、旧版回看、替换附件、写入失败及迟到结果，不能污染另一份资料。任务 3、5。
5. 看完长对话再重整，人工修订不会消失，未答问题与旧原文始终可辨。任务 2、7、8。

## 验证与提交

每次把 `suite` 设为任务给出的测试类名或过滤表达式。新接口尚不存在时先记录预期的编译失败，接口可编译后检查行为断言。仅 iOS 可运行的交互测试不能算作 Mac 通过。

```sh
scratch="$(mktemp -d)"
swift test --package-path ios --disable-swift-testing --scratch-path "$scratch/mac" --jobs 3 --filter "$suite"
xcodegen generate --spec ios/project.yml
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath "$scratch/ios" -jobs 2 \
  CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO build-for-testing
```

各任务最后一步以该任务的实际文件组成 `files` 数组，执行 `git add -- "${files[@]}"`、`git diff --cached --check -- "${files[@]}"`、`git commit -m "$message" -- "${files[@]}"`。交接、产品规格和验收记录由主代理单独维护。

---

### Task 1: 复核跨节 AI 关系与旧存档

**Files:** 新建 `Organization/OrganizationRelation.swift`。更新 `Organization/{OrganizationCloud,OrganizationArchive,OrganizationJobs,OrganizationStore}.swift`。新增 `Cloud/OrganizationRelationTests.swift`。

**Interfaces:** 沿用 `OrganizationCloud.answer(data:status:evidence:)`。增加 `OrganizationCloud.Result.relations: [OrganizationRelation]`，空为默认值。`OrganizationArchive.Edition` 兼容旧版缺字段。`OrganizationRelation` 保存关系类型、说明和两端原卡、小节、锚点，提供 `references(_ materials: ChapterMaterials) -> Bool`。

- [ ] **Step 1**　先写 `testSummaryAndRelationShareSource`。以真实编号构造两节选文。补齐跨节摘要、虚构编号、非选段、自连、重复、越章、无关系旧包、损坏条目、存档往返和请求体白名单。

```swift
XCTAssertEqual(result.items.count, 2)
XCTAssertEqual(result.relations.count, 1)
XCTAssertEqual(result.relations.first?.from.cardID, first.id)
```

- [ ] **Step 2**　用上面的 Swift 命令过滤 `OrganizationRelationTests`。确认新增断言失败或预期接口缺失。
- [ ] **Step 3**　仅扩展章末提示和可选回包 `relations`。以 `from`、`to` 引用两节不同原卡的 `mark` 编号，`kind` 取 support、contrast、prerequisite、example，`reason` 为简短理由。逐条过滤，双端各自校验，不改变摘要规则、材料预算、版本或发送条件。经原事务保存并校验。
- [ ] **Step 4**　过滤 `OrganizationRelationTests|OrganizationCloudTests|OrganizationStoreTests|OrganizationCoordinatorTests`，确认执行了新增用例且零失败。
- [ ] **Step 5**　按本项路径提交「增加有原文依据的跨分支关系」，附测试证据和风险交接，由独立审查者核对。

### Task 2: 生成整章结构和实时原卡

**Files:** 新建 `Organization/ChapterMap.swift`、`Organization/ChapterMapEdits.swift`、`Cloud/ChapterMapTests.swift`。

**Interfaces:** `ChapterMap.init(review: OrganizationReview, sections: [ChapterMaterials.Section], cards: ChapterCards, edits: ChapterMapEdits, supplements: Bool, current: Bool)`。提供章节标题与版次、小节父子、主题组、唯一原卡索引、建议、提炼及有向关系。`ChapterMapEdits` 是 Codable、Equatable、Sendable 的本机调整值，默认为空。

- [ ] **Step 1**　先写 `testAllEightSectionsKeepOneCardPerIdentity`。覆盖空章、无卡父节的个人后代、同词异位、无依据小节、重复命中、改组、关闭补充、摘要原消息、历史版、删卡与恢复。

```swift
XCTAssertEqual(map.sections.count, 8)
XCTAssertEqual(Set(map.cards.map(\.id)), expectedIDs)
XCTAssertEqual(map.cards.count, expectedIDs.count)
```

- [ ] **Step 2**　用上面的 Swift 命令过滤 `ChapterMapTests`。确认新增断言失败或预期接口缺失。
- [ ] **Step 3**　按阅读顺序和深度还原小节，用原节和卡 ID 区分来源与展示组。个人调整优先于有效的 AI 主题和默认小节。没有可靠依据就回退原节。按消息和附件 ID 核对实时原卡。AI 摘要与关系提供带出处的展示状态和可核对的原建议。
- [ ] **Step 4**　过滤 `ChapterMapTests|ChapterMaterialsTests|OrganizationAdoptionTests`，确认执行了新增用例且零失败。
- [ ] **Step 5**　按本项路径提交「投影完整章节和可核对的原卡关系」，附测试证据和风险交接，由独立审查者核对。

### Task 3: 保存个人布局、归组及提炼决定

**Files:** 更新 `Organization/{ChapterMap,ChapterMapEdits,OrganizationArchive,OrganizationStore}.swift`，新建 `Organization/ChapterMapStore.swift`、`Cloud/ChapterMapStoreTests.swift`。

**Interfaces:** `OrganizationReview.mapEdits: ChapterMapEdits` 读取本章调整。`BookLibrary.editMap(_ change: ChapterMapChange, in shown: OrganizationReview, cards: ChapterCards, sections: [ChapterMaterials.Section], current: Bool) throws` 在库队列完成核验及写回。`ChapterMapChange` 表示移位、恢复自动位置、改组、新主题、改名折叠、接受或移除关系、修订与拒绝提炼。

- [ ] **Step 1**　先写 `testReorganizingPreservesManualDecisionsAndRejectsStaleWrites`。补齐同材料两次增强、结果更换随机 ID、删后重划、编辑原文后待核对、上一版只读、同名重导、坏坐标和写失败。

```swift
XCTAssertEqual(reopened.mapEdits, saved)
XCTAssertEqual(reopened.edition?.version, originalVersion)
XCTAssertEqual(try originalRecord(), unchangedRecord)
```

- [ ] **Step 2**　用上面的 Swift 命令过滤 `ChapterMapStoreTests`。确认新增断言失败或预期接口缺失。
- [ ] **Step 3**　沿用章节存档的原子更新，旧档没有调整时按空处理。落盘前核对本次导入、在看的章与结果、当前卡及目标。稳定来源匹配，保留已修订的内容和原建议，不在存档复制卡、手写和聊天。明示人工决定的来源，不把新回包自动套给旧建议。
- [ ] **Step 4**　过滤 `ChapterMapStoreTests|ChapterMapTests|OrganizationStoreTests|OrganizationCoordinatorTests`，确认执行了新增用例且零失败。
- [ ] **Step 5**　按本项路径提交「保存章节脑图调整并保护旧版本」，附测试证据和风险交接，由独立审查者核对。

### Task 4: 布局、连线和视口几何

**Files:** 新建 `Organization/ChapterMapLayout.swift`、`Organization/ChapterMapViewport.swift` 和 `Cloud/ChapterMapLayoutTests.swift`。

**Interfaces:** `ChapterMapLayout.init(map: ChapterMap)` 产出 `bounds: CGRect`、节点框、容器、分支路径和带名称的关系端点。`ChapterMapViewport` 提供适应、屏幕和画布坐标换算、聚焦缩放及有限范围平移。

- [ ] **Step 1**　先写 `testFitDragAndCollapsedEdges`。覆盖八节三处、深层小节、零尺寸、窄屏、重叠检测、长章、倍率 2 下移动 50 点、移组带动子卡、折叠隐藏与重开。

```swift
XCTAssertTrue(frames.allSatisfy { layout.bounds.contains($0) })
XCTAssertEqual(dragAtDoubleScale.width, 25, accuracy: 0.01)
XCTAssertTrue(visibleEdgesHaveVisibleEnds)
```

- [ ] **Step 2**　用上面的 Swift 命令过滤 `ChapterMapLayoutTests`。确认新增断言失败或预期接口缺失。
- [ ] **Step 3**　章主题连接并排分支及下级结构，容器包住内容，按真实尺寸排布。应用持久位移并重新计算范围与线。不要用均匀缩小整张列表模拟。保证默认布局无重叠、可读倍率可恢复、极值不产生非有限结果。
- [ ] **Step 4**　过滤 `ChapterMapLayoutTests|ChapterMapTests|ChapterMapStoreTests`，确认执行了新增用例且零失败。
- [ ] **Step 5**　按本项路径提交「实现二维布局与视口坐标换算」，附测试证据和风险交接，由独立审查者核对。

### Task 5: 连接阅读会话并核实每个出处

**Files:** 新增 `App/ReaderSession+ChapterMap.swift`、`ChapterMapSessionTests.swift`。更新 `App/ReaderSession+OrganizationReview.swift`、`Organization/OrganizationAdoption.swift`、`Cloud/OrganizationAdoptionTests.swift`。

**Interfaces:** `OrganizationSnapshot.chapterMap(supplements: Bool) -> ChapterMap`，`ReaderSession.editMap(_ change: ChapterMapChange, from snapshot: OrganizationSnapshot) async throws`。沿用 `ReaderSession.openSource(_:from:)`、`OrganizationReview.destination(_:cards:)`、`ReaderSession.editCard(_:title:note:)`。

- [ ] **Step 1**　先写 `testReplacedInkCannotOpenFromOldSnapshot`。检查旧手写副本被移除或同位置替换、同页同词两卡、外章注记、失效快照、换书只读、写失败、标题修改保留备注和草稿。

```swift
XCTAssertEqual(current, .source(.ink(replacement.page, replacement.region)))
XCTAssertEqual(record.cards[cardID]?.attachments, [replacement])
```

- [ ] **Step 2**　用上面的 Swift 命令过滤 `OrganizationAdoptionTests`。确认新增断言失败或预期接口缺失。
- [ ] **Step 3**　在现有会话锁内复查可写条件与最新材料。前后两次定位核实同一原卡的当前副本和锚点。成功再刷新，失败保留原卡与可恢复入口。只读预览不切书、不写入。
- [ ] **Step 4**　过滤 `OrganizationAdoptionTests|ChapterMapStoreTests`，确认执行了新增用例且零失败。同时编译无签名 Debug 测试包，确认 TEST BUILD SUCCEEDED。
- [ ] **Step 5**　按本项路径提交「接入脑图编辑会话并复核原卡与手写来源」，附测试证据和风险交接，由独立审查者核对。

### Task 6: 在输出中呈现可操作的二维画布

**Files:** 更新 `App/OrganizationOutput.swift`。新增 `App/ChapterMapCanvas.swift`、`App/ChapterMapNodes.swift`、`App/ChapterMapWorkspace.swift`，可按需独立分出画布手势文件。更新 `ios/VibeReadingUITests/OrganizationUITests.swift`，新建 `ios/VibeReadingUITests/ChapterMapUITests.swift` 及 `Cloud/ChapterMapInteractionTests.swift`。

**Interfaces:** `ChapterMapWorkspace` 接收 `OrganizationSnapshot`、`ReaderSession`、`OrganizationActions` 和异步保存回调。画布使用任务 4 的几何，选中对象按稳定身份传给详情。`map.canvas`、`map.outline`、`map.fit`、`map.zoomIn`、`map.zoomOut` 提供可访问标识。

- [ ] **Step 1**　先写 `testPinchingDoesNotCommitDrag`。增加缩放、单次拖放、手势取消、重建时视口保持和任务 4 连接的可执行测试。UI 用例检查从阅读和书库进入脑图、切大纲、适应和折叠。

```swift
XCTAssertEqual(committedMoves.count, 0)
XCTAssertNil(unexpectedSelection)
```

- [ ] **Step 2**　用上面的 Swift 命令过滤 `ChapterMapInteractionTests`。确认新增断言失败或预期接口缺失。
- [ ] **Step 3**　脑图和大纲并列切换，已有大纲用例显式切换，不削弱原断言。显示章名、状态、层级、容器、内容、色彩、跨支关系、折叠计数。绘制区独立响应平移、缩放、拖动和点击，保留大字与窄屏入口。只读也能临时展开。
- [ ] **Step 4**　过滤 `ChapterMapInteractionTests|ChapterMapLayoutTests|ChapterMapTests`，确认执行了新增用例且零失败。同时编译无签名 Debug 测试包，确认 TEST BUILD SUCCEEDED。
- [ ] **Step 5**　按本项路径提交「在输出中展示可缩放和拖动的章节画布」，附测试证据和风险交接，由独立审查者核对。

### Task 7: 原卡详情、归组与建议核对

**Files:** 更新 `App/{ChapterMapWorkspace,OrganizationReview,OrganizationOutput}.swift`。新增 `App/ChapterMapDetail.swift`、`App/ChapterMapInspector.swift`、`Cloud/ChapterMapReviewTests.swift`。复用 `Cards/CardActions.swift` 的 `CardEditor`，更新 `ios/VibeReadingUITests/ChapterMapUITests.swift`。

**Interfaces:** 用同一 `ChapterMap` 和当前 ID 驱动卡、组、提炼、关系详情，复用 `OrganizationCard`、`InkPreview`、`OrganizationActions`、任务 5 的保存和定位。可独立提取共享展示逻辑。

- [ ] **Step 1**　先写 `testRevisionAndRejectionAreSharedByBothViews`。覆盖重开后修订与拒绝、归组改名、关系双方依据、未答与更正、卡片原题和来源区分、过期操作。

```swift
XCTAssertEqual(edited.displayText, revision)
XCTAssertEqual(edited.original.summary, original.summary)
XCTAssertFalse(visible.contains(rejectedID))
```

- [ ] **Step 2**　用上面的 Swift 命令过滤 `ChapterMapReviewTests`。确认新增断言失败或预期接口缺失。
- [ ] **Step 3**　点选打开可滚动的完整内容，允许编辑原卡短标题、显式改组、新建和改名主题、恢复自动位置。将 AI 推断与作者原文分开，显示有方向的两端证据和理由，可接受或移除。查看原建议、修订、拒绝摘要并同步大纲。如包含离线手动关系，用两张当前原卡和固定语义创建，另标为「我的关系」。只读不露写操作。
- [ ] **Step 4**　过滤 `ChapterMapReviewTests|ChapterMapStoreTests|ChapterMapTests`，确认执行了新增用例且零失败。同时编译无签名 Debug 测试包，确认 TEST BUILD SUCCEEDED。
- [ ] **Step 5**　按本项路径提交「支持原卡展开、主题归组和逐条核对建议」，附测试证据和风险交接，由独立审查者核对。

### Task 8: 自制样章的端到端复验

**Files:** 新建 `Cloud/ChapterMapJourneyTests.swift`。补充 `ios/VibeReadingUITests/ChapterMapUITests.swift`、`ios/Fixtures/DebugFixture.swift` 和 `ios/Fixtures/SamplePDF.swift` 中需要的隔离样例。主代理维护 `README.md`、`PROJECT_STATUS.md`、产品规格和本轮验收记录。

**Interfaces:** 复用现有 `CloudPDFTestCase`、`OrganizationCoordinator`、`BookLibrary`、`ReaderStore` 及任务 1 至 7 的事实接口。调试样例限定在 `#if DEBUG` 和显式样例参数。

- [ ] **Step 1**　先写 `testMapSurvivesTwoEditionsWithoutDuplicatingCards`。制备同词跨页、彩色手写、长对话、旧回复及未发送内容。刻意检查空白章、跨节证据、手动移动、改组后重开、改备注和手写、重整与失败。

```swift
XCTAssertEqual(sectionIDs.count, 8)
XCTAssertEqual(personalSectionIDs.count, 3)
XCTAssertEqual(Set(restoredIDs), Set(originalIDs))
XCTAssertEqual(sentAfterMapEdits, sentBeforeMapEdits)
```

- [ ] **Step 2**　用上面的 Swift 命令过滤 `ChapterMapJourneyTests`。确认新增断言失败或预期接口缺失。
- [ ] **Step 3**　通过真实本机持久化和注入传输贯穿用户路径，断言两端精确位置、原卡数、版次、人工调整和实际请求不含额外信息。已有路径未失败时做反向对照证明测试可捕捉回归。只对发现的缺口做直接修复和复审。
- [ ] **Step 4**　过滤 `ChapterMapJourneyTests|ChapterOrganizationJourneyTests`，确认执行了新增用例且零失败。同时编译无签名 Debug 测试包，确认 TEST BUILD SUCCEEDED。
- [ ] **Step 5**　按本项路径提交「贯穿章末整理、脑图重开和原卡回跳」，附测试证据和风险交接，由独立审查者核对。

## 整体验证

从最终提交导出干净源码。分别执行不带过滤的 Mac 命令和加 `-c release` 的版本，对照实际执行的测试名称。通用 iOS 用上面的 Debug 命令，再将配置改为 Release、动作改为 `build`。核对界面测试在产物中，区分编译和运行。对分支与 `a0438c5` 之间的完整改动独立终审。按 [五项验收](https://github.com/anbulang/vibe-reading/issues/13) 记录证据和真机缺口，不代勾验收。
