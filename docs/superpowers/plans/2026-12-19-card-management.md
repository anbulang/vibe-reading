# 卡片编辑、删除与撤销 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让读者直接调整旧标记、管理卡片与手写附件，并短时撤销删除。

**Architecture:** 沿用 `ReadingCard` 的身份、来源和本地存储。在 `ReaderSession` 按书管理短时撤销，SwiftUI 复用同一个菜单，PDFKit 的拖柄单独处理旧选区。

**Tech Stack:** iPadOS 18+、Swift 6、SwiftUI、UIKit、PDFKit、PencilKit、XCTest。

**Spec:** [修改与删除标记和卡片](../specs/2026-12-19-card-management-design.md)

## Global Constraints

仅用真实 iPad、自制 PDF 和隔离目录。保留原书和墨迹。全卡直接删除、10 秒撤销。保留「标记 ●」「解释」和松手标黄。当前会话直接执行，保留工作区既有改动。

## Review Focus

- 改标题或备注后取消标记，重新打开仍可恢复资料。
- 正在回答时删卡再撤销，过期结果不回写，请求仍可重试。
- 连续删除、重新选中同一段、换书，撤销不覆盖新内容。
- 多个手写副本移除第一份后定位正确，最后一个来源不会丢失。
- 旧卡精调保留个人内容，跨页、精确冲突不误合并。

---

### Task 1: 编辑与撤销

**Files:** `ios/VibeReading/Cards/{ChapterCards,CardManagement}.swift`、`ios/VibeReading/App/ReaderSession.swift`、`ios/VibeReadingTests/CardManagementTests.swift`。

**Interfaces:** `ReadingCard.customTitle`、`note` 均为 `String?`。会话提供 `editCard(_:title:note:)`、`deleteCard(_:)`、`removeAttachment(_:from:)`、`undoRemoval()` 和标记操作。均使用卡片与附件 UUID。

- [x] 写旧存档、个人文字、移除高亮、连续删除与撤销、过期回复、附件和只读保护测试。断言 `XCTAssertTrue(session.record.isValid)`、`XCTAssertEqual(restored.record.cards[id], expected)`，验证空标题、原页笔迹、失败重试和书籍隔离。
- [x] 定向构建观察新接口缺失。保留旧版对照包，在 iPad 可用时依次运行对照包和修正版。
- [x] 新增可选字段、按卡修改、仅撤销受影响字段的删除记录和过期清理。更新当前对话、列表位置与原页显示，立即排队落盘。
- [x] 运行 `VibeReadingTests/CardManagementTests`，上述用例全部通过后核对本组差异。

### Task 2: 精调历史选段

**Files:** `ios/VibeReading/Reader/SelectionController.swift`、`ios/VibeReading/Cards/{ChapterCards,CardConversation,CardManagement}.swift`、`ios/VibeReadingTests/SelectionControllerTests.swift`。

**Interfaces:** `adjustHighlight(_:to:)` 以旧卡 UUID 与同页 `TextAnchor` 更新来源，返回是否成功。普通拖选与已保存卡片的拖柄区分处理。

- [x] 在自制页上先选 `window`，结束选文再轻点、拖柄。断言 `XCTAssertEqual(session.record.cards.items.map(\.id), [card.id])`、原标色和会话不变。复现旧实现多卡。
- [x] 保留按字符调整。冲突退回、越页回退，不覆盖其他标记。保留旧提问的引文依据。
- [x] 运行 `VibeReadingTests/SelectionControllerTests`、`VibeReadingTests/ChapterCardsTests` 和 `VibeReadingTests/CardConversationTests`，确认旧操作无回归。

### Task 3: 统一入口和设备验收

**Files:** `ios/VibeReading/Cards/{CardActions,CardList,ConversationPane,AttachmentPane}.swift`、`ios/VibeReading/App/ReaderScreen.swift`、`ios/VibeReadingUITests/ReaderJourneyTests.swift`、`README.md`、`docs/product/mvp-v0.3.md`、`PROJECT_STATUS.md`。

**Interfaces:** 两处 `CardActions` 读取最新卡片，`reader` 顶部显示独立撤销按钮。测试入口为 `-vr-fixture fresh`。

- [x] 写界面测试，断言 `XCTAssertTrue(app.buttons["card.actions"].waitForExistence(timeout: 5))`、编辑后保留原引文、删卡无二次确认和撤销回卡。
- [x] 实现 44 点菜单入口、编辑器、换色与取消、手写移除、删除与撤销提示。同步说明与验收步骤。
- [x] 按[真机命令](../../../README.md#本地运行)生成工程并构建。运行完整单元与集成测试及相关界面测试。真机不可用时仅验证设备构建，记录缺项。
- [x] 复核无签名 Release、文档链接、`git -c core.fileMode=false diff --check` 及审查结果。如部署，恢复正常阅读版并核对个人资料一致。更新交接。

## 2026-12-19 验证结果

已在机主的 iPad 上使用自制样书运行 `xcodebuild build-for-testing` 与 `test-without-building`。关闭截图和录制，使用 `-vr-fixture fresh` 启动独立目录，重开测试用 `resume`。先编译各版，机主确认设备空闲后依次运行。原始版本 3 项、审查前版本 6 项在预期位置失败，最终版本相同 9 项全部通过。

单元和集成测试一次通过 118 项，其中卡片管理 19 项、选区 21 项。界面测试分三批通过 2、7、2 项，共 11 项。4 项新界面检查覆盖从对话直接删除及撤销、编辑和去高亮后重开、取消编辑与换色精调、恢复极光紫与整卡删除后重开。合计 129 项通过，未跳过用例。

真机首次传输断线，另有两次启用自动化超时，均发生在执行用例前。经 Wi-Fi 重连、启动隔离样书并重装临时测试程序后完成。原阅读版未卸载，已用同一签名覆盖安装正常阅读包并移除本次临时测试程序。个人资料校验与待测的手写操作见[项目状态](../../../PROJECT_STATUS.md#验证与限制)。
