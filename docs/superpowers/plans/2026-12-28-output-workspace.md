# #14 输出工作区 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在完整章节的二维脑图旁，用笔、键盘和声音留下自己的讲解，跨次续写、回放、补充或从头再讲。

**Architecture:** 保留 #12 的章节路由和 #13 的图与来源核对。讲解用书目实例和章节页范围划分，草稿、已完成版本与媒体独立存放。纯 Swift 状态与存储用临时样书定向测试，SwiftUI 负责显示，PencilKit 和系统采集只在显式操作时写入。

**Tech Stack:** Swift 6、iPadOS 18+、SwiftUI、PencilKit、AVFoundation、AVKit、ScreenCaptureKit / ReplayKit、XCTest、XcodeGen。

**Spec:** [已确认的工作区设计](../specs/2026-12-28-output-workspace-design.md)，[Issue #14](https://github.com/anbulang/vibe-reading/issues/14)。

## Global Constraints

- 从 #13 已整合主线导航的 `36d8692` 开始。reader.json 管原卡和 PDF 笔迹，organization.json 管章节材料和脑图。输出记录不入原卡和章末请求。
- 默认引导讲解。主操作是「录音」，更多内为「录屏并录音」。无相机，无自动录制，无自动评价。反馈以完成记录 ID 交给 #15。
- 只跑必要定向测试和通用 iPad 编译。全量回归、模拟器、iPad 占用、真实密钥及外部服务全部排除。测试数据仅使用合成书和临时目录。
- 本文文件名相对 `ios/`。逻辑在 `VibeReading/Output/`，设备界面在 `VibeReading/App/`，测试在 `VibeReadingTests/Cloud/` 或 `VibeReadingTests/Library/`。每步只提交该步文件。

## Review Focus

1. 空重讲、只浏览、权限取消和全部撤销，均不抢走原来的讲解或创建空草稿。
2. 同书重导、同名书、重整和拆章，已有稿可区分，过期写入不得附着到新书。
3. 更换视口、收起脑图、键盘和首笔碰到提示，纸面不重置，已看提示不当成表达。
4. 拒绝、中断、迟到回调或完成与停止同时发生，已封口片段保留，入口不会自动重新采集。
5. 回放途中擦除再补写，声音对应当时的板书，补充和原稿不能相互覆盖。

---

在项目根目录设置 `scratch` 为本轮可写的临时目录。下文“定向 X”均指 `swift test --package-path ios --disable-swift-testing --scratch-path "$scratch/mac" --jobs 3 --filter 'X'`，通过须有实际用例且零失败。设备编译为 `xcodegen generate --spec ios/project.yml` 后执行 `xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$scratch/ipad" -jobs 3 CODE_SIGNING_ALLOWED=NO build`。核对本轮新增的界面用例时仅使用 `build-for-testing`，不执行整套测试。

### Task 1: 本章讲解、草稿和回看时间线

**Files:** 新建 `Output/OutputLesson.swift`、`Output/OutputInk.swift` 和 `Cloud/OutputLessonTests.swift`。

**Interfaces:** `OutputScope(bookID:entryID:pages:)` 定位书目与章。每章 `OutputArchive` 持有 `draft: OutputTake?` 和按时序保存的 `completed: [OutputTake]`。用 `OutputEditor(archive:)` 表示当前操作，`begin(_:)` 切换补充或重讲，`finish(at:)` 保留稳定 ID。每份讲解用 `OutputBoard`、`OutputStep`、`OutputClip` 和视口记录从相对毫秒回放的事件。

- [ ] **Step 1** 写 `testBrowsingAndEmptyRetellDoNotCreateDraft` 断言 `XCTAssertNil(editor.archive.draft)`。写 `testSupplementPreservesPredecessorAndRetellStartsBlank` 断言 `XCTAssertEqual(editor.archive.completed.first, first)`。核对撤销至原稿、切换模式、文字和擦除前后两个时点。
- [ ] **Step 2** 定向 `OutputLessonTests`，预期缺少讲解模型。
- [ ] **Step 3** 实现内容比较、表达时间、草稿恢复、补充继承和独立讲解。保留原始笔触，时间线复用未变化的笔画。有效内容才进入存档。
- [ ] **Step 4** 重跑同组，确认跨次重开、擦除和回看通过。
- [ ] **Step 5** 提交「保存同章讲解版本和按时间回看的原始表达」。

### Task 2: 存储和首页路由

**Files:** 新建 `Output/OutputStore.swift`、`Output/OutputHome.swift`、`Library/OutputStoreTests.swift`，按需更新 `Organization/OrganizationArchive.swift` 与 `Organization/OrganizationCatalog.swift`。

**Interfaces:** `BookLibrary.loadOutput(_:)` 和 `saveOutput(_:)` 输入 `OutputScope` 或 `OutputArchive`，返回核验后的 `OutputArchive`。用 `OutputHome` 按 `OrganizationRoute` 汇总最新草稿、最近整理与各书章节。系统产生文件名，验证来源路径、书目实例和写入版本。

- [ ] **Step 1** 写 `testColdOpenAndReimportRejectStaleSave` 对比重开和删书重导，`testHomeCountsChaptersAndKeepsDraftFirst` 断言两个版本同章只有一个入口、跨书草稿不被后台排序抢占。加入旧范围续讲、坏文件及失败重试。
- [ ] **Step 2** 定向 `OutputStoreTests`，预期缺少读写入口。
- [ ] **Step 3** 在书目录下用原子写入保存讲解，拒绝旧 revision，历史不可被覆盖。先存片段再引用。增加旧档可选整理时间，保留原有最近章作为回退。
- [ ] **Step 4** 定向 `OutputStoreTests|OrganizationAdoptionTests.testOutputCatalogCountsChaptersAndDoesNotMakeAnotherBookCurrent`。
- [ ] **Step 5** 提交「按书目和章节隔离草稿，汇总最近讲解与整理」。

### Task 3: 录音、录屏和中断

**Files:** 新建 `Output/OutputRecording.swift`、`App/OutputRecorder.swift`、`App/OutputScreenCapture.swift`、`Cloud/OutputRecordingTests.swift`，修改 `VibeReading/Info.plist`。

**Interfaces:** `OutputRecording` 区分空闲、准备、录制、暂停与收尾，`OutputRecorder` 以单次 token 保护回调。录制服务产生带类型、起点和实际时长的 `OutputClip`。不能用上一轮的结束回调停止新片段。

- [ ] **Step 1** 写 `testDeniedAndStaleCallbacksNeverRestart`、`testPauseExcludesWaitingAndFinishClosesOnce`，断言每个 token 最多提交一次、等待时间不计入片段、拒绝无新草稿、声音不可用时类型准确。
- [ ] **Step 2** 定向 `OutputRecordingTests`，预期录制状态尚不存在。
- [ ] **Step 3** 实现状态转换和系统适配。只声明麦克风，分段结束时验证文件并标注丢失范围。系统中断、后台和用户停止共用收尾路径。
- [ ] **Step 4** 定向同组并编译设备包，核对麦克风用途和未申请相机。
- [ ] **Step 5** 提交「增加读者主动开启的本机录音与应用内录屏」。

### Task 4: 推荐起点与双栏写字板

**Files:** 新建 `Output/OutputGuide.swift`、`App/OutputBoardView.swift`、`App/OutputGuideView.swift` 和 `Cloud/OutputGuideTests.swift`。复用 `ChapterMapCanvas.swift`、`ChapterMapNodes.swift`、`ChapterMapInteraction.swift`。

**Interfaces:** `OutputGuide` 仅从已核实的 `ChapterMap` 选个人卡。线索显示与完整材料分离，复用 `ChapterMapScene` 的同一几何。纸面以 `PKCanvasView` 显示原始笔画，`OutputEditor` 接收手写、键入和视口变化。

- [ ] **Step 1** 写 `testPersonalInkBeatsHighlightAndNoAnswerLeaks`、`testNoPersonalCardUsesTopicAndLayoutClamps`。断言自动起点和改选、无个人内容时回退、缩放与分隔边界、笔迹保存和还原。
- [ ] **Step 2** 定向 `OutputGuideTests`，预期缺少线索与比例逻辑。
- [ ] **Step 3** 左侧默认只显示线索，右侧白纸、颜色、橡皮、撤销、重做和键入。初始分隔 45/55，可拖动，窄窗收起。浅色提示忽略触摸。
- [ ] **Step 4** 重跑定向用例。设备包与工作区接入一起编译。
- [ ] **Step 5** 提交「复用二维脑图提供线索，保留大幅原生写字板」。

### Task 5: 进入、保存、续讲、完成与媒体回看

**Files:** 修改 `App/OrganizationOutput.swift` 和必要的 `App/ReaderScreen.swift`。新建 `App/OutputWorkspace.swift`、`App/OutputSession.swift`、`App/OutputPlayback.swift`、`App/OutputHomeView.swift` 与 `VibeReadingUITests/OutputWorkspaceTests.swift`。

**Interfaces:** `OutputSession` 协调编辑器与串行保存，`OutputWorkspace` 由当前 `OrganizationSnapshot` 打开。把原工作区保留为完整材料入口。播放器根据片段内时间与讲解时间显示原声、板书和录屏，历史按完成 ID 关联。

- [ ] **Step 1** 写 `testChapterOutputEntryAndEmptyVisit` 与 `testTypeResumeFinishAndRetell`，覆盖独立入口、开场、首笔提示不拦截、切模式、恢复、完成、空重讲和历史。能在 Mac 表达的保存竞争、完成和时间线另加可运行的逻辑断言。
- [ ] **Step 2** 先观察定向逻辑用例失败，界面只编译，不把未运行的界面场景计入通过数。
- [ ] **Step 3** 连接路由和工作区，保存失败保留可重试状态，离开与完成先收尾再导航。实现历史和回看，补充、放弃和从头重讲独立处理。
- [ ] **Step 4** 定向验证同组与设备编译。核对无后台自动开始录制，无空记录，完整材料仍可打开。
- [ ] **Step 5** 提交「接入讲解工作区和原声同步回看」。

### Task 6: 最短整章演练与交接

**Files:** 新建 `Cloud/OutputJourneyTests.swift`，更新受影响的输出入口用例、`README.md`、`docs/product/mvp-v0.3.md`、本计划和 `PROJECT_STATUS.md`。

**Interfaces:** 用合成章节调用前五项的实际 API，冷启动重读并与原卡、章末材料作对照。

- [ ] **Step 1** 写 `testChapterDraftReopenSupplementAndRetell`，核对表达不污染原卡和整理请求，两次完成与空白重讲不混淆。对发现的真实缺口先补失败断言。
- [ ] **Step 2** 只跑 #14 的 `Output(Lesson|Store|Recording|Guide|Journey).*Tests` 及改动直接涉及的入口。
- [ ] **Step 3** 确认通用 iPad 编译，验证相关链接和 `git diff --check`。独立审查本次差异，有实质问题按相同定向范围修正。
- [ ] **Step 4** 按已执行结果逐项标注。记录待真机与 #15 边界，提交「记录输出工作区的使用与验证边界」。
