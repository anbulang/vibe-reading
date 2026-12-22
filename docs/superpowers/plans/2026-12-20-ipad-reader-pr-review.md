# iPad 阅读原型 PR #8 评审修正计划

> 执行方式沿用 `superpowers:executing-plans`。实现、编译和真机运行分开记录。

**目标**　核实并修复 [PR #8](https://github.com/anbulang/vibe-reading/pull/8) 独立评审提出的保存、页码、缩放与选文问题，复审通过后再合入。

**架构**　沿用同一 PDFView、按页画布令牌、按文件比较修订号和既有选区状态。变更限于[第一阶段计划](2026-12-15-ipad-reader-prototype.md)的任务 2 至 4，不改变存档格式。

**技术栈**　Swift 6、PDFKit、PencilKit、XCTest、XcodeGen。

**规格**　[原型技术设计](../specs/2026-12-15-ipad-reader-prototype-design.md)、[真机走查 A5 和 C5](2026-12-15-ipad-reader-field-check.md)。

## 通用约束

- iPadOS 18 起。只在指定 iPad 上执行测试。每个用例用自制样书和独立临时目录，测试宿主使用 `-vr-fixture fresh`。不收集个人资料、屏幕录制和真机原笔迹。
- 以 `0ddf44d` 的应用代码作比较基准。2026-12-21 上午先按机主安排完成历史报告核对、本机构建和静态复核。下午机主确认 iPad 空闲，以下用例随[阅读反馈版](2026-12-21-reader-feedback.md#真机验收记录)运行。两次检查分开记载。
- 下面用例分别加入 `ios/VibeReadingTests/` 的同名测试类。从[开发和验证命令](2026-12-15-ipad-reader-prototype.md#开发和验证命令)取得测试入口。真机装好测试版后，正式回归结束须装回普通阅读版。

## 评审重点

| 操作 | 必须保留的行为 | 任务 |
|---|---|---|
| 上一笔回调前又空擦或取消下一笔 | 首笔仍能在离屏后写回起笔页，未确认前不显示已保存 | 1 |
| 跨章标记露出的邻页，再切到书写 | 旧卡仍能定位，撤销只影响实际当前页 | 2 |
| 封面与正文显示宽度不同 | 重开及改变窗口宽度时相对倍率与页内参照点不漂移 | 3 |
| 笔尖越过菜单并离开视口后返回 | 不自动建卡或解释，保留手动确认途径 | 4 |
| 旧版本被磁盘拒绝或重试时遇到更新版本 | 不误报已保存，不覆盖新数据，普通写入故障仍能重试 | 5 |

---

### 任务 1　等待上一笔的有效回调

- [x] 在 [ReaderRestorationTests](../../../ios/VibeReadingTests/ReaderRestorationTests.swift) 添加 `testEmptyEraseCannotDiscardPreviousLateStrokeOnPageExit`、`testCancelledNextStrokeCannotDiscardPreviousLateStrokeOnPageExit`、`testNextEmptyEraseDoesNotMaskFirstNotificationOfCapturedStroke`。断言 `XCTAssertFalse(session.canReportSaved)`，最终按原页读回纵坐标 113，邻页无记录。
- [x] 增加 `testDelayedNotificationOfCapturedStrokeCannotConfirmNextStroke`、`testTwoMissingStrokesDeliveredSeparatelyStayAttachedUntilBothArrive` 和 `testTwoMissingStrokesCanShareOneFinalDrawingNotification`。旧通知不能清掉新笔的等待，逐笔和合并交付均应读回纵坐标 20、60、160。
- [x] 运行本组用例，核对提前释放令牌或提前报告已保存的路径。
- [x] 在 [InkCanvas](../../../ios/VibeReading/Ink/InkCanvas.swift) 的 `canvasViewDidBeginUsingTool(_:)`、`cancelPencil()`、`canvasViewDidEndUsingTool(_:)` 和 `canvasViewDrawingDidChange(_:)` 区分尚未确认的前一笔与本次操作。只响应该画布的有效通知，单独空擦仍要正常结束。
- [x] 复跑 `ReaderRestorationTests` 和 `InkInteractionTests`，核对旧图重复通知与迟到压力。

### 任务 2　撤销按当前 PDF 页取栈

- [x] 在 [ReaderControllerTests](../../../ios/VibeReadingTests/ReaderControllerTests.swift) 添加 `testMarkInNextChapterCannotRedirectWritingUndoToNeighbor`。同时露出第 2、3 页，点第 3 页的卡，切换书写，检查 `XCTAssertFalse(a.canUndo)` 和 `XCTAssertTrue(b.canUndo)`。
- [x] 运行用例并核对实际可见文字、PDF 当前页和撤销栈。
- [x] 复核 [ReaderSession](../../../ios/VibeReading/App/ReaderSession.swift) 的卡片筛选、[ReaderController](../../../ios/VibeReading/Reader/ReaderController.swift) 的页码更新与 [PageOverlayProvider](../../../ios/VibeReading/Reader/PageOverlayProvider.swift) 的 `undo(redo: Bool)`。写入模式不能沿用邻章筛选出来的页码。
- [x] 复跑 `ReaderControllerTests` 和 `ReaderJourneyTests`，确认当前页及相邻页的撤销重做独立。

### 任务 3　按同一页采样和还原倍率

- [x] 在 ReaderRestorationTests 添加 `testRepeatedReopenUsesRotatedTargetWidthInsteadOfCoverWidth`。封面宽 612，正文裁切后旋转 90°，显示宽 740。以窗口宽 960、760 连续重开，核对 `XCTAssertEqual(saved.fitRatio, 1.5, accuracy: 0.01)`，上缘在目标点两点内。
- [x] 在 ReaderControllerTests 增加 `testFitRatioUsesTopAnchorEvenWhenNextWiderPageIsCurrent`，在 ReaderRestorationTests 增加 `testReopenAtChapterSeamUsesVisibleChapterAndKeepsPriorTopAnchor`。同时核对上缘的上一页和当前章的下一页，存档倍率维持 2 倍。
- [x] 实际布局后比较倍率、中心上缘和再次保存的页内点。
- [x] 在 ReaderController 的 `viewDidLayoutSubviews()` 和 `observePosition()` 中以所存页的显示宽度计算倍率，保留原有 1 到 5 倍限制。
- [x] 复跑 `ReaderRestorationTests`、`ReaderControllerTests`、`InkInteractionTests`。

### 任务 4　阻止越界后误建卡

- [x] 在 [SelectionControllerTests](../../../ios/VibeReadingTests/SelectionControllerTests.swift) 添加 `testLeavingViewportTowardMenuThenReturningCannotCreateMark`。停笔 350 毫秒后越界再返回，验证 `XCTAssertTrue(reader.session.record.cards.items.isEmpty)`，手动确认后只有一张绿卡。
- [x] 执行该用例，核对全新词的自动标记与旧高亮的删除入口。
- [x] 在 [SelectionController](../../../ios/VibeReading/Reader/SelectionController.swift) 的 `sample(_:)` 中分清真实菜单命中和越界移动，保留正常的滑选与手动确认。
- [x] 复跑 `SelectionControllerTests` 与 `PencilChoiceStateTests`。

### 任务 5　重试结果必须反映实际写入

- [x] 在 ReaderRestorationTests 添加 `testRetryCannotReportSavedWhenDiskAlreadyHasNewerRecord` 与 `testRetryOfFailedInkDoesNotAcknowledgeCompetingDiskRevision`。检查 `XCTAssertTrue(session.saveFailed)` 并独立读回磁盘上的更新版本。
- [x] 分别复现首次写入拒绝和故障重试时的版本冲突。
- [x] 在 [ReaderStore](../../../ios/VibeReading/Storage/ReaderStore.swift) 和 ReaderSession 的 `retry()` 保留版本拒绝信息，禁止将重试队列为空直接当成本次写入成功。
- [x] 复跑 `ReaderStoreTests`、`ReaderRestorationTests`、`CardManagementTests`，覆盖一般 I/O 故障恢复。

### 验证记录

- [x] `0ddf44d` 在 iPad 真机上的历史报告有 155 项单元及集成测试、25 项界面测试，零失败、零跳过。60 份 Swift 文件的校验值与此提交一致。
- [x] `e595e69` 的 168 个单元与集成测试、25 个界面测试方法均能在干净构建产物中找到。新增 13 项。独立 Codex 复审已通过。评审修正涉及 7 个应用文件和 3 个测试文件，旧报告仅覆盖原版。
- [x] iOS 编译器对 `PendingInk` 的 8 组分支完成静态检查，覆盖逐笔交付、合并回调、取消与空擦。没有执行设备程序或模拟器。
- [x] 2026-12-21 在真机以 `xcodebuild test-without-building -xctestrun` 运行上述测试类及全套。核对本计划新增的 13 个方法名，13/13 通过。应用代码为后续的 `4c74646`，测试修正见 `c911939`。未单独重跑合入时的历史包。
- [x] 核对[分批结果](2026-12-21-reader-feedback.md#真机验收记录)。完整批次通过 216 项，其余两项界面测试复测通过。最终 218 项通过，零跳过。合成笔画只验证回调路径，实笔 A5、C5 仍待走查。
- [x] 从提交的干净快照生成工程。运行 `xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Release -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build` 和 Debug 的 `build-for-testing`，两者均已成功。
- [x] 运行 `git diff --check origin/main...HEAD`，核对文档、私有文件隔离和应用代码复审结论。远端合并结果以 [PR #8](https://github.com/anbulang/vibe-reading/pull/8) 为准。
