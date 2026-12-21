# iPad 阅读反馈三项改进 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让读者清楚标记去向，一次点按复制手写，回看对话时不被新回复打断。

**Architecture:** 复用 ReaderSession 保存管线与现有提示。卡片身份贯穿原文、附件和对话。提取的笔迹保持独立，视口跟随由每张卡自己的对话视图管理。

**Tech Stack:** Swift 6、iPadOS 18、SwiftUI、UIKit、PDFKit、PencilKit、XCTest、XcodeGen。

**Spec:** [阅读反馈设计](../specs/2026-12-21-reader-feedback-design.md)

## Global Constraints

只使用已配对的 iPad 与独立样书。先为各组编写回归用例并核对旧实现失败，构建使用本轮独立的 DerivedData。集中安排真机时间，编译和静态检查不算设备通过。保留原签名、图标、书库和当前分支上的其他修复。按任务做本地提交，不推送。

运行目录为仓库根目录。设置 `DD=$PWD/ios/.build/feedback-20261221/tests`，设备就绪后设置本地变量 `IPAD`。有新增 Swift 文件时执行 `xcodegen generate --spec ios/project.yml`。每组使用以下命令构建与按类验收，替换测试目标、类和唯一报告名。

```sh
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$DD" -parallel-testing-enabled NO COMPILER_INDEX_STORE_ENABLE=NO build-for-testing
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Debug -destination "platform=iOS,id=$IPAD" -derivedDataPath "$DD" -parallel-testing-enabled NO -only-testing:"$TARGET/$CLASS" -resultBundlePath "$REPORT" test-without-building
xcrun xcresulttool get test-results summary --path "$REPORT"
```

Expected: 构建成功。对照用例因旧行为失败，修正后指定用例全部通过且无跳过。

## Review Focus

- 旧存档、保存冲突、删除后重划和首次提示的顺序。
- 窄菜单的可读性、点按边界及占位解释的颜色。
- 同页重复引文、同章跨页、跨章、用户改选和迟到的写入。
- 圈空后立即重圈、取消与写入失败对原迹、附件和工具的影响。
- 新回复与上翻、键盘、快速发送同时发生时的视口和未读状态。

---

### Task 1: 让标记、删除与解释反馈准确

**Files:** `ios/VibeReading/{Cards/{ChapterCards,CardActions,CardList,ConversationPane},Reader/{SelectionMenu,SelectionController},App/{ReaderSession,ReaderScreen},Ink/InkSession}.swift`，`ios/VibeReadingTests/{SelectionControllerTests,ReaderRestorationTests}.swift`，`ios/VibeReadingUITests/ReaderJourneyTests.swift`。

**Interfaces:** 由卡片派生操作文案。只有保存成功且内容仍有效才发出对应的一次性提示。保持持久化格式兼容。

- [x] 新增原文与卡片菜单、无示例提示、首次落盘、失败重试和重开回归。核对旧版的「删除」「解释」及缺少提示。
- [x] 统一文案与可访问标签，按保存回调区分首次标记和原页书写。保留错误、重试与撤销。
- [x] 构建、静态核对并本地提交 `c4b45d6`。复审后在 `94a36c2` 补充待保存、未标记和取消高亮的反馈。
- [x] 真机运行 SelectionControllerTests、ReaderRestorationTests、LocalExplanationTests 及对应 ReaderJourneyTests 用例。
Expected: 同卡两处会话一致，只有首次有效保存提示一次，去高亮可保留内容且删除可撤销。

### Task 2: 从套索预览一次点按复制到刚才的卡

**Files:** `ios/VibeReading/{App/ReaderSession,Reader/ReaderController,Cards/{AttachmentEditor,AttachmentPane,CardConversation},Ink/LassoOverlay}.swift`，`ios/VibeReadingTests/AttachmentEditorTests.swift`，`ios/Fixtures/DebugFixture.swift`，`ios/VibeReadingUITests/ReaderJourneyTests.swift`。

**Interfaces:** 使用独立的明确定位目标与现有卡片 ID。预览记录选中笔数。提交成功才发出卡片定位事件，失败可重试。

- [x] 先写圈空重试、同章跨页、歧义和失效、保存失败与目标定位测试。核对旧版无快捷动作、空圈退出且无目标定位。
- [x] 预览增加笔数与明确去向。区分追加和替换，校验目标，保留原页。圈空只清圈线，主动取消和成功恢复工具。
- [x] 构建、静态核对并本地提交 `974c1d4`。复审后在 `94a36c2` 将旧写入重试纳入预览锁定范围，防止途中改选。
- [x] 真机运行 AttachmentEditorTests 和隔离样书的快捷复制用例。
Expected: 目标明确时一次追加，不确定时回退选卡，成功定位目标，替换和失败均不损失其他数据。

### Task 3: 聊天历史不自动跳转

**Files:** `ios/VibeReading/Cards/{CardConversation,ConversationPane,CardList}.swift`，`ios/VibeReadingTests/CardConversationTests.swift`，`ios/Fixtures/DebugFixture.swift`，`ios/VibeReadingUITests/ReaderJourneyTests.swift`。

**Interfaces:** 消息身份与滚动位置决定跟随策略，单卡独立状态。仅隔离样书可注入可控回复。

- [x] 先写旧消息、新回复、发送、聚焦、回底及换卡测试。核对旧版消息数变化时无条件回底的行为。
- [x] 用原生滚动信息跟踪读者是否离开底部，提供「有新回复」按钮和主动恢复跟随。
- [x] 构建、静态核对并本地提交 `9d72c30`。`4c74646` 增加刚开始滑动的边界检查，并将自动化与手动实书副本的重开记录分离。
- [x] 真机运行 CardConversationTests 和长对话界面回归。
Expected: 查看历史时旧气泡留在视口，点击提示后最新回复可见，输入草稿和正常发送保留。

## 最终验证

- [x] 单独使用 `build` 构建 Debug 正常版和无签名 Release。正常版使用原来的个人开发签名，保留「文件」目录、图标和单窗口设置，不含测试插件。
- [x] 在 `4c74646` 上使用 `nm` 和 `xcrun swift-demangle` 按名称比对 60 份 Swift 源文件及测试包。190 项单元与集成测试、28 项界面测试已编译，保留原来 193 项，增加 25 项。旧基线对照包包含 12 项共同接口上的回归用例。
- [x] 去掉单类筛选运行全套 iPad 自动化，核对结果包的名称、通过数与跳过数。覆盖恢复签名阅读版，核对个人存档与应用状态。
- [x] 同步产品规格与 PROJECT_STATUS，检查链接和 `git diff --check`，完成整组独立复审。
Expected: 设备自动化与实笔观察分别报告，未实测项明确保留。无无关更改和远端操作。

## 真机准备

使用测试包中的 `.xctestrun` 时，给单元测试宿主指定独立的 `-vr-fixture fresh -vr-automation` 目录。界面测试会自动创建和切回自己的隔离样书。先核对正常阅读包的签名、图标、`UIFileSharingEnabled`、`LSSupportsOpeningDocumentsInPlace`，保留原有个人阅读数据。测试前后仅比较文件相对路径、大小和修改时间。不得卸载阅读 App。

当前机器的构建与结果位于 Git 忽略的 `ios/.build/feedback-20261221`。其中 `compare` 为对照包，`tests` 为首轮测试包，`next` 为修正测试后的包，`reader` 为正常阅读版，`release` 为无签名构建。对照包从 `ca782d5` 导出，只注入样书、辅助标识、受控回复和能在两版同时运行的测试。使用结果时核对代码版本和报告，不把编译计为通过。

## 真机验收记录

2026-12-21，iPad Air 11 英寸（M3），iPadOS 27.2，经 Wi-Fi 运行。应用源码对应 `4c74646`，测试调整见 `c911939`。阅读、套索和长对话三组新增 25 项全部通过。按测试方法名核对编译产物和设备结果，原有 180 项、[前次评审新增的 13 项](2026-12-20-ipad-reader-pr-review.md#验证记录)也全部通过。

| 结果包 | 验收内容 | 实际结果 |
|---|---|---|
| `control-02`、`review-controls` | 旧版行为及独立复审指出的两条问题 | 12 项旧版差异、2 项复审问题在预期断言处复现，单独计数 |
| `all-02` | 无筛选全套测试 | 190 项单元与集成测试全部通过。28 项界面测试通过 26 项，取消编辑未收起，长对话等待动画通知超时 |
| `retry-01` | 仅重跑调整后的两个界面测试 | 单击取消后换色、调整选段通过。单击新回复后回到最新消息、保留草稿并返回卡片通过 |
| 逐名合并 | 每个方法只计最后一次运行 | 218/218 通过，0 跳过。两批之间应用和样书源码相同，只有两个重跑的方法发生变化 |

首次运行发现 PDFKit 在跨章布局完成后才更新当前页。两项测试先检查视口中央，再等当前页与会话同步，仍核对上缘所在页、章节和倍率。测试宿主使用独立样书，移除强制指定样书编号的启动参数，避免覆盖用例的独立偏好设置。界面测试改为等待表单或发送按钮可用，核对键盘和提示位置后各点一次。保留对原选段、消息位置、草稿和回复内容的断言。

本次用 `xcodebuild test-without-building -xctestrun "$DD/Build/Products/ReaderFeedback.xctestrun" -destination "platform=iOS,id=$IPAD" -parallel-testing-enabled NO -resultBundlePath "$REPORT"` 执行。此处 `DD` 指向本次 `next` 目录，运行前已检查宿主参数与测试助手标识。完整批次和复测分别保存报告，以 `xcrun xcresulttool get test-results tests --path "$REPORT"` 读取逐项结果。

开发签名的安装名额已满，临时工程复用本项目已有的界面测试助手标识。未修改正式工程标识，未卸载应用。15:28 已原位装回带原图标与「文件」访问的正常阅读版和原测试助手。核对了安装回执与版本。个人书库 5 份文件的相对路径、大小、修改时间与测试前一致，未读取个人书页或笔记内容。

**画面观察**　`history-with-draft` 显示横屏键盘弹出后「有新回复」遮住了旧消息的一部分。旧消息位置、按钮点击和草稿保留通过。下次调整布局时应核对提示与旧消息是否重叠。手写样本为合成笔画，解释为本地预设，实笔和三人试用按[走查单](2026-12-15-ipad-reader-field-check.md)另验。
