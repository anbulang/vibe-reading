# 横屏输入时收紧原文摘录 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在上轮 167.5 点高的横屏消息区里，让第一条两行回答完整可读，保留原文和当前输入。

**Architecture:** 在现有对话滚动区内按焦点和实际可见高度调整来源。卡片切换沿用原来的视图身份。顶栏、输入栏、存储与跟随策略保持独立。

**Tech Stack:** SwiftUI、iPadOS 18+、XCTest。

**Spec:** [聊天阅读约定](../specs/2026-12-21-reader-feedback-design.md#3-阅读聊天历史时不跳走)和[上一版实测](2026-12-21-chat-reply-visibility.md#界面实测)。

## Global Constraints

沿用当前阅读分支，保留工作区已有修改。仅用获准空闲的 iPad 和独立样书，测试后原位恢复正常阅读版、原有助手并核对个人书库文件元数据。不可用时单独记录未执行项。只做本地提交，提交后对照下列重点独立审查本轮差异。

## Review Focus

- 先输入与先收到回复两种顺序都能看清第一条回答。
- 回看历史中段时，键盘和来源重排不挪动正在读的消息。
- 展开长摘录能收起，核对提示、备注和手写附件仍可访问。
- 320 点窄栏和大字号保留展开与返回原文的独立点按范围。
- 软键盘收起或可用高度充足时保留原来的来源展示，手动展开不串卡。

---

### Task 1: 缩短输入时的来源区域

**Files:** [ConversationPane.swift](../../../ios/VibeReading/Cards/ConversationPane.swift)、[CardList.swift](../../../ios/VibeReading/Cards/CardList.swift)、[CardConversationTests.swift](../../../ios/VibeReadingTests/CardConversationTests.swift)、[ReaderJourneyTests.swift](../../../ios/VibeReadingUITests/ReaderJourneyTests.swift)。

**Interfaces:** 保留 `chat.history`、`chat.source`、`chat.newReply`、`chat.draft`。小高度下用 `chat.excerpt` 展开当前来源。复用 `locateCard` 和既有的选段、备注、附件组件。

- [x] 在两条横屏历史测试中检查首条回答在消息区内完整可见。用本轮同机对照验证旧版无法通过。
- [x] 增加来源显示状态和真实视图测量测试，覆盖键盘收放、长引文、窄栏、字号、离开顶部和回到顶部。
- [x] 在原滚动区内显示单行摘录，页码独立可点。展开完整来源可收回，输入框继续持有焦点。
- [x] 补充界面操作测试，核对展开收起、草稿续写、回原文、新回复提示和原阅读位置。
- [x] 复现竖屏菜单无法点按，隔离后台列表标题栏。实际展开菜单再返回，检查列表关闭按钮恢复。
- [x] 运行 `xcodebuild build-for-testing`，构建签名正常版和无签名 Release。核对二进制方法名及隔离样书配置。
- [x] 按[上轮命令](2026-12-21-chat-reply-visibility.md#验证记录)在 iPad 执行对话测试及新增用例，条件允许时移除筛选执行全套。检查截图、实际边界和恢复回执。
- [x] 校验链接及 `git diff --check`，更新项目状态。只提交本次修改。

## 真机对照

使用 iPad Air 11 英寸（M3，iPadOS 27.2）和本地样书。横屏消息区宽 413 点，顶部在 152.5 点。打开软键盘后，消息区高度从 589.5 点缩至 167.5 点，下缘为 320 点。旧版的首条回答从 303.5 点开始，高 77 点，只能看到 16.5 点。`red-01` 在检查回答边界时失败。

输入有焦点、消息区高度小于 320 点且在顶部时才收紧摘录。320 点是这版的布局阈值。查看历史中段时保持顶部内容高度，回到顶部再按当时空间调整。历史消息各自保存的引文不变。

### 定位与回归

- `focus-01` 和 `focus-02` 的竖屏菜单检查失败。`narrow-control` 在旧版通过，`narrow-updated` 在新版单跑仍失败。`pair-01` 延长等待后仍不能操作。辅助功能记录中，列表关闭按钮与对话菜单的横坐标、尺寸相同，纵坐标仅差 1 点。
- 单独移除新增滚动回调未解决问题。把列表分组后，系统仍能找到透明列表上的关闭按钮。`probe-only-visible` 保留原列表及 64 点标题栏高度，只在列表可见时创建标题栏内容，竖屏成功打开「编辑卡片」所在的菜单。返回列表后「收起卡片」可点。
- `focus-02` 里还有一次页码定位失败。录屏确认自动键入字符期间系统临时收起了键盘，测试点到了普通来源入口。改为等待键盘和单行摘录就位，核对「回到第 1 页原文」后再点击。保留键盘消失、草稿内容、原文位置三项检查。
- `focus-03` 竖屏菜单已通过。一次快速滚动后页码只露出 1 点，自动化却报告可点。原文标题顶部为 41 点，尚未滚到开头。此时弹键盘前后首条回答都在 186 点，符合中途不重排的约定。测试改为再下拉一次，确认摘录与页码完整进入视口。
- `focus-04` 的单行摘录、展开、续写及页码已通过。主动发送用例中，自动化在输入法切换期间取得了纵坐标 700 点的触点，键盘就位后的发送按钮中心为 354 点。改为等待软键盘和单行摘录，核对原问题文字、发送按钮可点且在键盘上方，点后验证发送状态、最新回复与跟随。
- `all-01` 全套 224/225。原定向 21 项再次通过。唯一失败为编辑卡片后重开。录屏中自动化输入标题后，键盘短暂收起，点击备注后焦点仍在标题。改为等键盘可见后点备注框中心，新增保存前两处值校验，保留重开后的标题、备注、卡片数和重新标记检查。原先与修订后共 7 份二进制及配置文件的校验值对照中，只有界面测试二进制变化。

### 复测方式

最终定向命令比首轮多一项编辑备注复测。使用项目的 `VibeReading` scheme 和 `generic/platform=iOS` 构建签名测试包、正常阅读版和无签名 Release。只在本地测试副本中复用机主原有测试助手的标识。保持独立样书启动参数，正常版保留原有图标和「文件」访问。用本机的设备标识与构建目录替换以下变量。

```sh
chat_device_tests() {
  xcodebuild test-without-building -xctestrun "$DD/Build/Products/ReaderChat.xctestrun" \
    -destination "platform=iOS,id=$IPAD" -parallel-testing-enabled NO -jobs 2 \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 600 \
    -maximum-test-execution-time-allowance 720 -collect-test-diagnostics never "$@"
}
chat_device_tests -resultBundlePath "$FOCUS" \
    -only-testing:VibeReadingTests/CardConversationTests \
    -only-testing:VibeReadingUITests/ReaderJourneyTests/testReadingHistoryDoesNotJumpOnReplyOrFocusAndBadgeReturnsToLatest \
    -only-testing:VibeReadingUITests/ReaderJourneyTests/testNewReplyWhileTypingKeepsKeyboardAndReadingPosition \
    -only-testing:VibeReadingUITests/ReaderJourneyTests/testNewReplyLeavesNarrowSidebarHistoryAndControlsVisible \
    -only-testing:VibeReadingUITests/ReaderJourneyTests/testHistoryFollowsAtEndAndOwnSendReturnsToLatest \
    -only-testing:VibeReadingUITests/ReaderJourneyTests/testCompactExcerptExpandsInPlaceAndPageReturnsToSource \
    -only-testing:VibeReadingUITests/ReaderJourneyTests/testEditCardAndUnmarkPreservesSourceAfterRelaunch
chat_device_tests -resultBundlePath "$ALL"
xcrun xcresulttool get test-results summary --path "$FOCUS"
xcrun xcresulttool get test-results tests --path "$ALL"
```

## 验收结果

`focus-05` 于 2026-12-22 07:59 在真机通过 21/21，零跳过。按测试名称核对 16 项对话单元及集成测试和 5 项界面测试。四个横屏场景分别覆盖展开再收起、主动发送、打字中收到回复、先收到回复再打字。小高度下的首条回答均完整可见。出现「有新回复」时，实测提示与消息区相隔 7 点。

| 同一份样书的画面 | 优化前 | 优化后 |
|---|---|---|
| 键盘展开时消息区高度 | 167.5 点 | 167.5 点 |
| 首条回答顶部纵坐标 | 303.5 点 | 211 点 |
| 77 点高的首条回答可见部分 | 16.5 点 | 77 点，下方还余 32 点 |
| 来源操作 | 原文与页码分行 | 摘录 301.5 × 44 点，页码 63.5 × 44 点，相隔 8 点 |

窄栏测量使用真实 SwiftUI 视图，320 点侧栏扣除两侧各 20 点，放入含换行的长引文、须核对标志与四位数页码。四档字号下分别测量收起与展开状态的单行操作区。上表中首条回答的尺寸来自样书的系统当前字号，其他字号不据此推断能显示的行数。

加入编辑备注用例后，`focus-06` 于 08:13 在同一台 iPad 通过 22/22，包含 16 项单元和集成测试、6 项界面测试。相同的四组回答位置与上表一致。共比对 7 张截图，包括修复前 1 张以及修复后的普通、输入、展开、两种回复顺序和竖屏画面。

`all-02` 于 08:30 结束。相同测试包无筛选执行 225/225 通过，零跳过。按方法名对应 194 项单元及集成测试、31 项界面测试，包含上述 22 项。对比两轮最终运行的设备标识、60 份 Swift 源文件和编译产物，结果一致。四组回答位置和页码点按范围均与定向测试一致。Xcode 有 6 次等待动画完成通知超时，随后继续运行，最终无失败项。

签名测试包和正常阅读版、无签名 Release 均构建成功。正式交付的阅读原型沿用开发签名、应用标识、图标和「文件」访问能力，无 XCTest 插件。08:31 原位装回正常阅读版和原测试助手，安装回执与设备实际安装路径一致。5 份个人书库文件的相对路径、大小和修改时间未变。没有打开个人书籍。

结果包和离线截图报告保存在本机 `ios/.build/chat-excerpt-20261222`。所有对话使用本地示例。此次没有使用模拟器，未验证实体键盘、实笔或断网，人工 B14 和新手观察另计。
