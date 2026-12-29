# #14 输出工作区 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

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

- [x] **Step 1** 写 `testBrowsingAndEmptyRetellDoNotCreateDraft` 断言 `XCTAssertNil(editor.archive.draft)`。写 `testSupplementPreservesPredecessorAndRetellStartsBlank` 断言 `XCTAssertEqual(editor.archive.completed.first, first)`。核对撤销至原稿、切换模式、文字和擦除前后两个时点。
- [x] **Step 2** 定向 `OutputLessonTests`，预期缺少讲解模型。
- [x] **Step 3** 实现内容比较、表达时间、草稿恢复、补充继承和独立讲解。保留原始笔触，时间线复用未变化的笔画。有效内容才进入存档。
- [x] **Step 4** 重跑同组，确认跨次重开、擦除和回看通过。
- [x] **Step 5** 提交「保存同章讲解版本和按时间回看的原始表达」。

### Task 2: 存储和首页路由

**Files:** 新建 `Output/OutputStore.swift`、`Output/OutputHome.swift`、`Library/OutputStoreTests.swift`，按需更新 `Organization/OrganizationArchive.swift` 与 `Organization/OrganizationCatalog.swift`。同时在 `Books/BookLibrary.swift` 核对清空后可续写的原稿身份。

**Interfaces:** `BookLibrary.loadOutput(_:)` 和 `saveOutput(_:)` 输入 `OutputScope` 或 `OutputArchive`，返回核验后的 `OutputArchive`。用 `OutputHome` 按 `OrganizationRoute` 汇总最新草稿、最近整理与各书章节。系统产生文件名，验证来源路径、书目实例和写入版本。

- [x] **Step 1** 写 `testColdOpenAndReimportRejectStaleSave` 对比重开和删书重导，`testHomeCountsChaptersAndKeepsDraftFirst` 断言两个版本同章只有一个入口、跨书草稿不被后台排序抢占。加入旧范围续讲、坏文件及失败重试。
- [x] **Step 2** 定向 `OutputStoreTests`，预期缺少读写入口。
- [x] **Step 3** 在书目录下用原子写入保存讲解，拒绝旧 revision，历史不可被覆盖。先存片段再引用。增加旧档可选整理时间，保留原有最近章作为回退。
- [x] **Step 4** 定向 `OutputStoreTests|OrganizationAdoptionTests.testOutputCatalogCountsChaptersAndDoesNotMakeAnotherBookCurrent`。
- [x] **Step 5** 提交「按书目和章节隔离草稿，汇总最近讲解与整理」。

### Task 3: 录音、录屏和中断

**Files:** 新建 `Output/OutputRecording.swift`、`Output/OutputScreenRequest.swift`、`App/OutputRecorder.swift`、`App/OutputScreenCapture.swift`、`Cloud/OutputRecordingTests.swift`，修改 `VibeReading/Info.plist`。

**Interfaces:** `OutputRecording` 区分空闲、准备、录制、暂停与收尾，`OutputRecorder` 以单次 token 保护回调。录制服务产生带类型、起点和实际时长的 `OutputClip`。不能用上一轮的结束回调停止新片段。

- [x] **Step 1** 写 `testDeniedAndStaleCallbacksNeverRestart`、`testPauseExcludesWaitingAndFinishClosesOnce`，断言每个 token 最多提交一次、等待时间不计入片段、拒绝无新草稿、声音不可用时类型准确。
- [x] **Step 2** 定向 `OutputRecordingTests`，预期录制状态尚不存在。
- [x] **Step 3** 实现状态转换和系统适配。只声明麦克风，分段结束时验证文件并标注丢失范围。系统中断、后台和用户停止共用收尾路径。
- [x] **Step 4** 定向同组并编译设备包，核对麦克风用途和未申请相机。
- [x] **Step 5** 提交「增加读者主动开启的本机录音与应用内录屏」。

### Task 4: 推荐起点与双栏写字板

**Files:** 新建 `Output/OutputGuide.swift`、`App/OutputBoardView.swift`、`App/OutputGuideView.swift` 和 `Cloud/OutputGuideTests.swift`。复用 `ChapterMapCanvas.swift`、`ChapterMapNodes.swift`、`ChapterMapInteraction.swift`。

**Interfaces:** `OutputGuide` 仅从已核实的 `ChapterMap` 选个人卡。线索显示与完整材料分离，复用 `ChapterMapScene` 的同一几何。纸面以 `PKCanvasView` 显示原始笔画，`OutputEditor` 接收手写、键入和视口变化。

- [x] **Step 1** 写 `testPersonalInkBeatsHighlightAndNoAnswerLeaks`、`testNoPersonalCardUsesTopicAndLayoutClamps`。断言自动起点和改选、无个人内容时回退、缩放与分隔边界、笔迹保存和还原。
- [x] **Step 2** 定向 `OutputGuideTests`，预期缺少线索与比例逻辑。
- [x] **Step 3** 左侧默认只显示线索，右侧白纸、颜色、橡皮、撤销、重做和键入。初始分隔 45/55，可拖动，窄窗收起。浅色提示忽略触摸。
- [x] **Step 4** 重跑定向用例。设备包与工作区接入一起编译。
- [x] **Step 5** 提交「复用二维脑图提供线索，保留大幅原生写字板」。

### Task 5: 进入、保存、续讲、完成与媒体回看

**Files:** 修改 `App/OrganizationOutput.swift` 和必要的 `App/ReaderScreen.swift`。新建 `App/OutputWorkspace.swift`、`App/OutputSession.swift`、`App/OutputPlayback.swift`、`App/OutputHomeView.swift`、`Output/OutputDraft.swift`、`Library/OutputDraftTests.swift` 与 `VibeReadingUITests/OutputWorkspaceTests.swift`。

**Interfaces:** `OutputSession` 协调编辑器与串行保存，`OutputWorkspace` 由当前 `OrganizationSnapshot` 打开。把原工作区保留为完整材料入口。播放器根据片段内时间与讲解时间显示原声、板书和录屏，历史按完成 ID 关联。

- [x] **Step 1** 写 `testChapterOutputEntryAndEmptyVisit` 与 `testTypeResumeFinishAndRetell`，覆盖独立入口、开场、首笔提示不拦截、切模式、恢复、完成、空重讲和历史。能在 Mac 表达的保存竞争、完成和时间线另加可运行的逻辑断言。
- [x] **Step 2** 先观察定向逻辑用例失败，界面只编译，不把未运行的界面场景计入通过数。
- [x] **Step 3** 连接路由和工作区，保存失败保留可重试状态，离开与完成先收尾再导航。实现历史和回看，补充、放弃和从头重讲独立处理。
- [x] **Step 4** 定向验证同组与设备编译。核对无后台自动开始录制，无空记录，完整材料仍可打开。
- [x] **Step 5** 提交「接入讲解工作区和原声同步回看」。

### Task 6: 最短整章演练与交接

**Files:** 新建 `Cloud/OutputJourneyTests.swift`，更新 `Books/LibraryBatch.swift`、`App/LibraryBatchView.swift` 与 `VibeReadingUITests/LibraryJourneyTests.swift` 的删书范围，核对受影响的输出入口用例、`README.md`、`docs/product/mvp-v0.3.md`、本计划和 `PROJECT_STATUS.md`。

**Interfaces:** 用合成章节调用前五项的实际 API，冷启动重读并与原卡、章末材料作对照。

- [x] **Step 1** 写 `testChapterDraftReopenSupplementAndRetell`，核对表达不污染原卡和整理请求，两次完成与空白重讲不混淆。对发现的真实缺口先补失败断言。
- [x] **Step 2** 只跑 #14 的 `Output(Lesson|Store|Recording|Guide|Draft|Journey)Tests` 及改动直接涉及的入口。
- [x] **Step 3** 确认通用 iPad 编译，验证相关链接和 `git diff --check`。独立审查本次差异，有实质问题按相同定向范围修正。
- [x] **Step 4** 按已执行结果逐项标注。记录待真机与 #15 边界，提交「记录输出工作区的使用与验证边界」。

## 本轮验证

本轮按 MVP 节奏只验证 #14 及原有章节入口。没有占用 iPad、启动模拟器、读取个人书库、请求云端模型或运行全量回归。

| 入口或场景 | 已检查 | 仍需 iPad 确认 |
|---|---|---|
| 单章、多章、跨书 | 同名区分、按章去重、只推荐草稿、续读标识不变、拆章后旧稿续讲 | 书库返回、阅读页和窄窗路线 |
| 脑图与写字板 | 个人卡优先级、线索隐藏答案、缩放位置、分隔边界、原生笔画往返 | 首笔、手掌、撤销、旋转和键盘 |
| 引导与自由 | 模式、卡片身份、纸面位置和查看提示的来源可恢复 | 切换同一画布、辅助功能朗读 |
| 录音和录屏 | 取消、过期回调、暂停、无声标识、片段写入次序和中断状态 | 系统共享面板、麦克风、录制原件、声画同步 |
| 续讲与完成 | 存储空间不足、重导、并发输入、失败重试、离开时长剔除 | 后台打断、真实设备抬笔立即返回 |
| 再讲一点与重讲 | 继承原稿、空白退出、独立历史、损坏原笔迹、按时点恢复、读者原卡及整理输入未变 | 历次记录的点击和播放，#15 后续按讲解 ID 关联反馈 |

独立审查后补充了回归用例。旧系统取消待授权的录屏，迟到的成功回调必须先停止再丢弃。采集流和媒体文件分别结束，文件写完或等到超时才处理片段。连写时按未交付的笔数等待，超时保留现场，不能提前完成。用可控回调验证了这些顺序。

拆章后允许清空再写原草稿，交叉回看时复用同章编辑器。补讲只加空白不建版本。确认放弃无需先写入已失败的修改，撤回成功才清理未引用的片段。单书与批量删除均提示历次讲解、录音、录屏也会删除。

Mac 使用自制 PDF、临时书库、合成笔画和测试录制器。讲解模型 10 项、草稿 7 项、存储 6 项、录制 7 项、引导 4 项、整章演练 3 项，另有跨书入口、同页卡片朗读顺序和改章名保留脑图各 1 项，共 40 项通过，0 失败。复查使用以下命令。将 `scratch` 指向本轮临时目录。

```sh
swift test --package-path ios --disable-swift-testing --scratch-path "$scratch/mac" --jobs 3 \
  --filter 'Output(Lesson|Store|Recording|Guide|Draft|Journey)Tests|OrganizationAdoptionTests.testOutputCatalogCountsChaptersAndDoesNotMakeAnotherBookCurrent|ChapterMapReviewTests.testCanvasCardHeaderDistinguishesSameWordBySourceOrderAtEveryZoom|ChapterMapStoreTests.testRenamingChapterWithoutHeadingsKeepsPersonalThemeAndDecisions'
xcodegen generate --spec ios/project.yml
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath "$scratch/ipad" -jobs 3 \
  CODE_SIGNING_ALLOWED=NO build-for-testing
```

通用 iPad App 和两种测试包编译成功。核对了产物的麦克风用途，没有声明相机或照片库权限。两条新增界面用例和受影响的材料、脑图及删书用例仅编译。存储测试的片段使用临时字节文件，无法据此判断真实音视频质量或可播放性。

## PR 合并前复验

2026-12-30 00:13，对应 [PR #25](https://github.com/anbulang/vibe-reading/pull/25) 的 `c70daf8` 源码。

| 场景 | 修正和回归 |
| --- | --- |
| 进入后台时仍在保存 | 收尾等已有写入结束。快速回到前台后，要等上一次收尾结束再恢复编辑。再次切到后台仍会停录。 |
| 切章或回看后继续 | 成功离开后暂停计时，保留末笔和录制片段实际结束时间。自动保存和保存失败不暂停计时。 |
| 整理结果更新 | 只显示与当前线索和展开状态一致的脑图，已替换卡片不能继续响应点击。 |
| 打开整章参考 | 确认对应版次显示后记一次。章节标题、分组、关系和可见补充参与核对。旧记录保留查看时间，无法核对版次时明确标注。单卡引用单独核对。 |
| 录制尚未结束 | 正在录制或收尾时不显示「已保存」，避免把上次板书保存结果当成本段音视频的状态。 |

独立审查后新增 11 项回归。复用上面的筛选条件，在 Mac 上分别加 `-c debug` 和 `-c release` 运行，每种配置首轮 51 项通过，再用 `--skip-build` 各复跑 4 轮。逐轮比对 51 个测试名，均无失败或跳过。使用临时书库、自制 PDF、合成笔画和可控回调。

通用 iOS 无签名 Debug `build-for-testing` 发现材料面板的显示开关与局部章节数据重名。显式引用 `self.materials` 后，Debug 测试包和 Release `build` 均构建成功。产物中已找到讲解生命周期代码，882 个单元和 93 个界面测试方法与源码一致。该版两个配置仅声明麦克风用途，后续修正见下文。构建提示未依赖 AppIntents，跳过相关元数据提取。

没有运行 iOS 测试、模拟器、真实设备、线上服务或全量回归。以上结果不能验证 Pencil 操作、系统授权、录音录屏质量、真实后台中断和音画同步。设备验收继续由 [#14](https://github.com/anbulang/vibe-reading/issues/14) 跟踪。

### 录屏中断与用途说明

2026-12-30 00:41，对应 `3891eb4` 和 `6647251`。

- [录屏用途](https://github.com/anbulang/vibe-reading/pull/25#discussion_r5088212841)。原配置及两个应用包均缺录屏用途。按照 [ScreenCaptureKit 说明](https://developer.apple.com/documentation/screencapturekit)，补上 `NSScreenCaptureUsageDescription`，明确应用内画面、可能出现的参考材料和本机回看。麦克风单独说明。测试分别核对源配置和应用包，排除相机、读写照片库权限。
- [中断前的片段](https://github.com/anbulang/vibe-reading/pull/25#discussion_r5088212834)。旧路径只在正常停止时写文件。[中断回调](https://developer.apple.com/documentation/replaykit/rpscreenrecorderdelegate/screenrecorder%28_%3Adidstoprecordingwith%3Aerror%3A%29)可能只交回[系统预览](https://developer.apple.com/documentation/replaykit/rppreviewviewcontroller)。旧系统改用 [应用内采样](https://developer.apple.com/documentation/replaykit/rpscreenrecorder/startcapture%28handler%3Acompletionhandler%3A%29)。画面使用首帧方向和尺寸，长边最多 1920 像素。转屏后保持比例，未覆盖处填黑。忽略应用播放声。只有请求和系统确认都允许时才写麦克风，确认前不保留音频。
- 按 [UIKit 的后台执行建议](https://developer.apple.com/documentation/uikit/extending-your-app-s-background-execution-time)在采集前申请后台时间。停录时立即拒收迟到样本，等待系统停止和文件写完。取消不发布文件。同名文件已出现时不覆盖、不关联。系统先停止时仍按实际可播放文件的时长保存，标明中断。未收到可用视频或写入失败时不添加空片段。
- 复现了收到两帧后系统已停止导致未写入、等待停录时迟到帧拉长时间、静音仍收到音频、文件发布冲突。增加 1 项权限和 12 项录屏回归。Mac 使用合成视频和 PCM，读回 H.264 画面及 AAC 音轨，核对单帧、旋转、采样率变化、静音和丢弃。使用上方命令的筛选条件，在 `Recording` 后加入 `|ReplayMovie`。Debug 和 Release 各 64 项，各 5 轮通过。
- 无签名 iOS Debug `build-for-testing` 与 Release `build` 均成功。核对编译产物中的 895 个单元和 93 个界面测试方法、两个用途说明及 Release 包内容。仅有跳过 AppIntents 元数据的构建提示。未运行 iOS 测试、真机、模拟器或真实服务。需分别在 ReplayKit 和 ScreenCaptureKit 真机路径核验授权、后台实际时限、系统中断、长时间录制、音画同步和回看。
