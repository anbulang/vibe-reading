# 对话新回复提示避让历史消息 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** iPad 横屏打字和回看历史时，可以看清旧消息，点一次「有新回复」即可回到最新消息。

**Architecture:** 复用对话顶栏的空白区域，与消息列表和输入框各自布局。保留 `ConversationScroll`、原来的输入焦点和每卡独立的草稿。

**Tech Stack:** SwiftUI、iPadOS 18+、XCTest。

**Spec:** [对话阅读](../specs/2026-12-21-reader-feedback-design.md#3-阅读聊天历史时不跳走)与[旧版真机观察](2026-12-21-reader-feedback.md#真机验收记录)。

## Global Constraints

沿用当前开发分支。本地提交，不推送。只有配对的 iPad 可运行应用测试。沿用隔离样书，结束后还原正常阅读版和原测试助手，核对个人书库元数据。

## Review Focus

- 按钮与消息视口在键盘展开前后都不相交。
- 显示提示时上翻位置稳定，输入框不失焦。
- 窄侧栏保留返回、模拟说明和菜单，触控区互不挤压。
- 一次点按可见最新回复，保留已输入的草稿。
- 原本在底部和主动发送时继续跟随消息。

---

### Task 1: 让新回复按钮离开滚动区域

**Files:** [ConversationPane.swift](../../../ios/VibeReading/Cards/ConversationPane.swift)、[ReaderJourneyTests.swift](../../../ios/VibeReadingUITests/ReaderJourneyTests.swift)、[CardConversationTests.swift](../../../ios/VibeReadingTests/CardConversationTests.swift)。

**Interfaces:** 继续用 `chat.newReply` 触发 `follow.returnToLatest()` 和 `scroll.scrollTo(edge: .bottom)`。保留 `chat.history`、`chat.draft`。

- [x] 在 `testReadingHistoryDoesNotJumpOnReplyOrFocusAndBadgeReturnsToLatest` 对键盘开合前后的消息视口断言 `XCTAssertFalse(history.frame.intersects(badge.frame))`，并核对顶栏控件和草稿。另查窄侧栏。
- [x] 用原真机布局数据或旧版实跑验证上述断言能检出遮挡。
- [x] 调整顶栏布局，去掉滚动区浮层，保留同一个点击处理和可访问名称。
- [x] 补充 `testNewReplyHeaderFitsNarrowSidebarWithoutMovingHistoryAtLargestText`。在 320 点宽度下测量顶栏，检查四档字号的宽度与显示提示前后的高度。增加 `testNewReplyWhileTypingKeepsKeyboardAndReadingPosition`，回复到达后不再点输入框，继续输入一个字符。
- [x] 用 `xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -destination 'generic/platform=iOS' build-for-testing` 检查编译，另构建正常阅读版及无签名 Release。
- [ ] 用[原有隔离配置](2026-12-21-reader-feedback.md#真机验收记录)定向执行长对话、窄屏和主动发送回归。在设备空闲时间允许时跑全套，按方法名验收并检查截图。
- [ ] 记录本轮验证边界，运行 `git diff --check` 和文档链接检查，只提交相关改动。
