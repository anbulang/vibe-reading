# 原页书写手势与画笔菜单 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal**　写字时保护原文位置，点画笔就能在其下方换笔种。

**Architecture**　沿用 `ToolState` 和 SwiftUI 浮动工具条。由阅读控制器处理纸面手势，沿用逐页 PencilKit 画布和当前存储格式。

**Tech Stack**　iPadOS 18+、Swift 6、SwiftUI、PDFKit、PencilKit、UIKit、XCTest。

**Spec**　[书写手势与画笔菜单](../specs/2026-12-20-writing-gestures-design.md)

## Global Constraints

仅用配对的 iPad 真机和本地自制样书。保留个人书库、既有校准样本、白猫图标与「文件」访问。手指、实笔和合成笔画分别记结果。

## Review Focus

- 浮动工具条移动后，笔种仍跟随画笔，两个选项均在可见范围。
- 换色、橡皮切回及笔身双击不会激活多个面板。
- 手掌早于或晚于笔尖落下时，避免缩放和跳页。
- 正常单指滚动与双指捏合仍可用，手指不留墨迹、不触发标记。
- 模式切换、离开页面和取消不会让下一次操作失效。

### Task 1 · 将笔种菜单定位到画笔

**Files**　`ios/VibeReading/Ink/InkPalette.swift`、`ios/VibeReading/App/ReaderScreen.swift`、`ios/VibeReadingUITests/ReaderJourneyTests.swift`。

**Interfaces**　读写 `session.tools.panel: PencilPanel?`，`.ink` 由浮动画笔呈现，`.color` 和 `.tools` 保留原来的入口。

- [x] 补 `testInkChoicesAppearUnderThePenButton`。检查 `XCTAssertGreaterThan(choices.minY, button.maxY)`，两种笔组成的菜单横向对准按钮。移动工具条、切换笔种、用橡皮后再切回画笔时都能操作。
- [x] 按[本地运行](../../../README.md#本地运行)构建设备测试包。旧版按钮底边 148.5 点，菜单选项顶边 108 点，水平中心相距 544.5 点。
- [x] 将笔种弹层锚点移到实际按钮，保持工具状态唯一，收起时核对面板类型。
- [x] 在 iPad 复跑位置用例和 `PencilToolPolicyTests`，核对水平居中、选中状态和关闭。书写界面用例与任务 2 联合复跑。
- [x] 拖近底部以及竖屏打开侧栏均已复现遮挡。修正后横屏、拖动、竖屏、底部四组菜单均居中，选项顶边低于画笔底边 25 点。能从底部回拖 80 点。竖屏侧栏打开时两种笔和重做都可点。

### Task 2 · 保护手掌先贴屏时的页面

**Files**　`ios/VibeReading/Reader/WritingTouchGuard.swift`、`ios/VibeReading/Reader/ReaderController.swift`、`ios/VibeReadingTests/WritingTouchGuardTests.swift`、`ios/VibeReadingUITests/ReaderJourneyTests.swift`。

**Interfaces**　`WritingTouchGuard` 只观察 PDF 区域的直接触屏。按当前模式、工具活动和 `majorRadius - majorRadiusTolerance` 决定是否保护触点。不访问 PDFKit 的私有子视图。

- [x] 补 `testWideContactBeforePencilDoesNotMoveOrZoomThePage`，让独立 Debug 样书提供大接触半径。对照正常手指的拖动与捏合，保护时检查 `XCTAssertEqual(frame.width, initial.width, accuracy: 1)` 和位置不变，回到选文后仍能滚动。
- [x] 覆盖半径下限 36 点、31.86 点普通拖动、容差、未知接触、落笔及套索时新接触和切模式。首轮对照未保护时页面移动 92.5 点，24 点试验值误拦普通拖动。
- [x] 用单个识别器保护该组触点，不拦截 PencilKit 画笔、套索、工具栏和侧栏。首次识别大触点即生效的策略已按任务 3 修订，手指全离开或取消后解除。
- [x] 复跑 `WritingTouchGuardTests`、普通触点对照和宽触点界面用例，检查选文和套索隔离。自动化手势与机主实测分开记录。

### 审查补测 · 离屏后的最终压力

**Files**　`ios/VibeReading/Ink/InkCanvas.swift`、`ios/VibeReadingTests/ReaderRestorationTests.swift`。

- [x] 第一次变化先收到估计压力 0.20，抬笔且仍待更新，离屏后再发同图通知。旧版存档和重挂均只读回 0.20。按最近已通知的绘图版本去重后，两个位置都读回 0.87。抬笔先采集、第一次正式回调即可结束的对照通过。使用合成笔画。

### 真机回归

- [x] 运行 `xcodebuild test-without-building`，用 `xcresulttool get test-results tests` 逐项核对。整套 167/167，边界修正后 154/154。检查无签名 Release 和正常阅读包，核对安装回执、图标与书库元数据。见[验证与限制](../../../PROJECT_STATUS.md#验证与限制)。
- [x] 打开原隔离样书，确认原来的 96 笔、0 张卡。机主试用确认画笔菜单正常，但双指缩放容易失效。已核对 `git diff --check`。双指问题的复测结果见任务 3。

### Task 3 · 核对双指缩放失效

**Files**　`ios/VibeReading/Reader/WritingTouchGuard.swift`、`ios/VibeReadingTests/WritingTouchGuardTests.swift`、`ios/VibeReadingUITests/ReaderJourneyTests.swift`。

- [x] 在隔离样书增加单个宽触点与普通触点一起捏合的对照。原版捏合后正文仍宽 715.42 点，修正后三次放大分别为 1062.82、1095.71、1062.82 点，每次都回到 715.42 点。仅指定触点宽度。
- [x] 双指先后落下、单个宽触点平移及落笔中保护已在真机测试。取消路径已检查清理逻辑，未单独注入系统取消。
- [x] 同机复跑手势与书写回归，保留原缓存及图标，重开同一份样书。09:17 机主确认缩放正常，贴掌稳定。

### Task 4 · 去掉落笔前的自绘圆点

**Files**　`ios/VibeReading/Ink/PencilInteractionController.swift`、`ios/VibeReadingTests/ReaderControllerTests.swift`。

- [x] 先验证原阅读器注册 1 个 Pencil 悬停识别器。移除它和预览视图，核对双击交互仍有且只有一个，离开页面后释放。09:17 机主确认圆点消失，落笔正常。

### Task 5 · 黑色墨迹在原页上的显示

**Files**　`ios/VibeReading/Ink/InkCanvas.swift`、`ios/VibeReading/Cards/AttachmentPane.swift`、`ios/VibeReadingTests/InkInteractionTests.swift`。

- [x] 在测试窗口分别指定浅色和深色外观，检查真实挂载的页画布。两支黑笔在深色外观下合成到白纸后，原页和副本的最暗像素都为 255，浅色对照均为 0。
- [x] 仅对画布和白底预览固定浅色外观。复跑后铅笔和钢笔在两种外观下最暗像素均为 0。阅读器仍响应外观切换，原页绘图数据和版本号不变。
- [x] 真机通过 152 项单元与集成测试、7 项书写界面测试，覆盖本轮新增的 21 项。恢复阅读版并重开同一份样书，停笔与重开时均为第 2 页，161 笔、2 张卡。其余 15 项选文和卡片界面用例仅在前版通过。
- [x] 09:48 [机主试写](../../../PROJECT_STATUS.md#2026-12-20-原页手写实测)确认黑色铅笔和钢笔在原页上均正常，旧黑笔迹也看得清。白底副本仅做真机渲染测试。

### Task 6 · 排查书写时单指滚动偶发失效

**Files**　`ios/VibeReading/Reader/WritingTouchGuard.swift`、`ios/VibeReadingTests/WritingTouchGuardTests.swift`、`ios/VibeReadingUITests/ReaderJourneyTests.swift`。

- [x] [实书走查](../../../PROJECT_STATUS.md#2026-12-20-实书跨页与缩放对齐)核对出 10 笔黑色与 0 张卡，单指滑动有时失效。保留实书和已验证的整笔橡皮结果，在独立空白页复测。
- [x] 在单独构建的测试用阅读器里对照普通单指、手指移动超过 7 点后再压宽。相同 105 点的拖动，普通触点使正文上移 90.5 点，变宽对照在移动至 11 点时被防误触拦截，正文未移动。该半径为测试参数。临时统计不进入正常阅读版。
- [x] 在正式测试目标复现上述单指问题，`scroll-red` 的变宽用例失败，另外两项通过。`scroll-policy-red` 指出普通单指移动时防误触一直处于观察状态。机主在空白校准页报告 10 次均跟手。诊断期间另观测到起初正常、滑动途中压宽的单指在正文移动后仍会触发拦截。不能将这些事件逐次对应到机主报告的 10 次。
- [x] 普通单指移动至少 4 点即交给 PDFKit。专项 10/10，整套 176/176。在自制页上复测单指中途变宽，上下交替 10 次均沿预期方向移动 88–92.5 屏幕点。Release 构建和正常阅读版签名通过，已清空临时统计，11:13 装回阅读版并重开原实书副本。第 49 页 9 条黑线仍在。
- [x] 11:46 实书复测。机主写了 10 笔，贴掌稳定，双指正常。单指仍有失败，先向上滑没问题，再连续向下滑多次没有反应。机主另行试过跨页、擦线和建卡。

### Task 7 · 复现上滑后连续下滑无反应

**Files**　`ios/VibeReading/Reader/WritingTouchGuard.swift`、`ios/VibeReadingTests/WritingTouchGuardTests.swift`、`ios/VibeReadingUITests/ReaderJourneyTests.swift`、`ios/Fixtures/DebugFixture.swift`、`ios/VibeReading/App/ReaderScreen.swift`。

- [x] 14:39 机主在同一份实书副本手动复测两组，上滑后连续下滑均正常。最近 60 条单指统计中没有手势被拦截，52 次第一次移动超过 7 点。已清空统计。[实书记录](../../../PROJECT_STATUS.md#2026-12-20-实书跨页与缩放对齐)与自制页的自动对照分开。
- [x] 自制页从第 3 页开始。普通单指先上滑再快速下滑三次均有效。首次移动和指腹变宽同时到达时，首次下滑的阅读位置变化为 0。手势判断将该单指当成手掌。两项直接回归均先观察到失败。改为沿用起滑前已有的普通接触判断。半径未知、静止时已变宽、正在落笔和套索仍保护书页。不能据此推断此前每次实书失效都由该条件触发。
- [x] 真机专项 14/14、整套 180/180，Release 构建和正常阅读版签名通过，临时统计已清空。15:00 已原位安装并重开实书副本，第 49、50 页笔迹和阅读记录均未变。
- [x] 21:45 机主在正常阅读版确认反向滑动在内的 10 次单指均跟手，速度正常，贴掌和双指缩放稳定。第 49 页快画 10 笔、慢写 10 笔，读回新增 20 笔，原有 27 笔采样坐标和第 50 页文件不变，卡片仍为 1 张。
