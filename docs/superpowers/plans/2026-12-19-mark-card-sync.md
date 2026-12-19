# 标记与卡片联动 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** PDF 标记和本章卡片互相定位，长按已有高亮可删除整卡。

**Architecture:** 会话用稳定卡片 ID 区分定位和对话。列表只响应明确的定位请求，原文重用保存的锚点。共用原来的删卡与撤销逻辑。

**Tech Stack:** iPadOS 18+、Swift 6、SwiftUI、UIKit、PDFKit、XCTest。

**Spec:** [双向定位](../specs/2026-12-19-mark-card-sync-design.md)

## Global Constraints

新选文松手标黄。保留聊天草稿、极光紫和手动选色、手写原迹及 10 秒撤销。仅用自制样书、隔离目录和实体 iPad。沿用当前会话及分支，保留工作区中先前的未提交内容。

## Review Focus

- 同页同词和重叠选段使用准确来源。
- 侧栏重排后仍可操作菜单，不滚回上次保存的另一张卡。
- 再次点击同一标记可从远处找回原卡，不会自动请求解释。
- 旧手势、换书、取消以及精调均不能误删。
- 删除有内容的标记后撤销可完整恢复，对另一处同词无影响。

---

### Task 1: 同步点选与定位

**Files:** `ios/VibeReading/App/{ReaderScreen,ReaderSession}.swift`、`ios/VibeReading/Cards/{CardList,CardConversation}.swift`、`ios/VibeReading/Reader/{ReaderController,SelectionController,PDFReader,HighlightLayer}.swift`、`ios/VibeReading/Ink/InkCanvas.swift`、`ios/VibeReadingTests/SelectionControllerTests.swift`、`ios/VibeReadingUITests/ReaderJourneyTests.swift`。

**Interfaces:** `ReaderSession.focusedCardID: UUID?` 独立于 `activeCardID`，将选中旧标记和点卡片定位区分处理。选区以 `TextAnchor.key` 比对。

- [x] 在旧版加入 `testPencilTapRevealsExistingCardWithoutStartingChat`，检查 `XCTAssertTrue(session.showsSidebar)`、`XCTAssertNil(session.activeCardID)`。界面验证卡片只定位、长列表反复定位和对话入口。
- [x] 对旧版运行上述测试，核对未展开侧栏及错误进入会话的失败。
- [x] 实现定位状态、点选分流、滚动请求和两侧描边。删除、章节切换和换书清理失效状态，侧栏重排后恢复准确选区。
- [x] 运行定位用例及原有选段、会话、卡片管理测试，核对相关差异。

### Task 2: 长按原文删除与恢复

**Files:** `ios/VibeReading/Reader/{SelectionController,SelectionMenu,PencilChoiceState,PencilSelectionGesture,ReaderController,PDFReader}.swift`、`ios/VibeReading/Ink/LassoOverlay.swift`、`ios/VibeReadingTests/{SelectionControllerTests,PencilChoiceStateTests}.swift`、`ios/VibeReadingUITests/ReaderJourneyTests.swift`。复用现有 `CardManagement.swift` 的整卡删除与恢复。

**Interfaces:** 仅长按原有高亮才显示 `selection.delete`，核对卡片 ID 和原文范围，调用 `ReaderSession.deleteCard(_:)`，撤销使用 `undoRemoval()`。

- [x] 加入 `testLongPressDeletesOnlyMarkedCardAndUndoRestoresDetails`，断言 `XCTAssertNil(session.record.cards[id])` 和 `XCTAssertEqual(session.record.cards[id], original)`。覆盖笔停留、滑选、短词命中、取消与拖柄。
- [x] 对旧版运行长按测试，核对「删除」缺失。
- [x] 增加独立的点按删除入口，与滑选分开。校验长按命中旧卡且未拖动，清除失效菜单，处理侧栏与安全区。
- [x] 用[本地运行命令](../../../README.md#本地运行)构建设备版，针对隔离样书执行 `xcodebuild test-without-building`，逐项核对结果，确认撤销和重开。核对签名与正常阅读版。同步当前规格和项目状态，执行 `git diff --check`。

## 2026-12-19 22:14 卡片入口简化

- [x] 按机主决定移除 `CardList.swift` 的右上角原文箭头，保留卡片正文定位、「⋯」和单独解释。同步产品规格与原型说明，在 `ReaderJourneyTests.swift` 已有卡片定位测试中检查多余入口不再出现。
- [x] 在 Mac 编译正常版和测试目标，核对签名与安装包，覆盖安装正常阅读版。按机主要求等 iPad 空闲后再做前台检查。
- [x] 22:37 在机主空出的 iPad 上先通过专项检查，再跑完整回归。「⋯」可点、没有重复的箭头按钮，点卡片能定位原文，单独点解释打开聊天，返回时仍选中同一卡片。完整回归通过 137 项单元与集成测试和 16 项界面测试，专项检查已包含在内。正常阅读版已恢复，六组阅读记录校验均一致。详见[真机验证记录](../../../PROJECT_STATUS.md#验证与限制)。

## 2026-12-19 20:07 真机结果（移除箭头前）

- Wi-Fi 配对 iPad，`xcodebuild build-for-testing` 后以 `-vr-fixture fresh` 或 `resume` 使用独立样书。用 `xcodebuild test-without-building` 分批执行，关闭截图、录屏和并行测试。通过 `xcrun xcresulttool get test-results tests` 核对每项结果。
- 对照版和中间版共出现 18 项不同的失败用例，最终均通过。最后两次运行分别通过 137 项单元与集成检查加 1 项定位复测、16 项完整界面检查。定位复测只计一次，共 153 项，0 失败、0 跳过。
- 已覆盖安装正常阅读版、移除本轮临时测试程序并核对原书库。见[验证与限制](../../../PROJECT_STATUS.md#验证与限制)。[走查单 B7–B11](2026-12-15-ipad-reader-field-check.md#卡片管理补测)保留实笔验收，自动化结果单列。
