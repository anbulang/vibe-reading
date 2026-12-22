# iPad 书库独立页面 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把书库与管理操作改成真正的页面，阅读页可一步回书库，保留分章、对话、存档和导入行为。

**Architecture:** 一个窗口沿用一个 `ReaderSession`。书库和阅读之间使用原生页面导航。管理任务在当前页面继续向下导航，书库内部按实际宽度显示分组栏。

**Tech Stack:** iPadOS 18、Swift 6、SwiftUI、PDFKit、XCTest、XcodeGen。

**Spec:** [独立页面设计](../specs/2026-12-22-library-pages-design.md)

## Global Constraints

- 本工作树内完成，不合并另一条阅读分支。单独签名验证，测试限隔离样书，不使用模拟器。
- 不改书库与笔迹存储格式。书库打开成功才切书，批量导入不改变阅读目标，删除必须确认。
- 不增加阅读页底栏，卡片聊天保留原侧栏。保留系统文件选择器、菜单和确认提醒。

## Review Focus

1. 空库、仅导入未读和删除当前书后，能直接选书或打开原件。
2. 软键盘、分组和布局变化不清空搜索和隐藏的勾选。
3. 旧书副本丢失时提示中的修复入口实际可用。
4. 分组、导入和批量删除来回不会发生多退一页、丢草稿或重复写入。
5. 阅读中进入分章或书库，返回时仍可继续原进度和对话。

---

### Task 1: 书库布局与查找入口

**Files:** `ios/VibeReading/Books/LibraryLayout.swift`、`ios/VibeReading/Books/BookLibrary.swift`、`ios/VibeReading/App/LibraryView.swift`、`ios/VibeReading/App/LibraryResults.swift`，新增 `ios/VibeReading/App/LibrarySidebar.swift`。测试见 `ios/VibeReadingTests/Library/LibraryLayoutTests.swift`、`ios/VibeReadingTests/Library/LibraryImportTests.swift` 和 `ios/VibeReadingUITests/LibraryJourneyTests.swift`。

- [x] 为 `LibraryLayout.sidebarWidth(available:accessibility:)` 写宽度断言。1194 点显示分组栏，600 点、辅助字号及无效宽度返回零。缺失副本提示应指向「书库」的「打开 PDF」，不再指向「欢迎页」。
- [x] 运行 `swift test --package-path ios --disable-swift-testing --filter 'LibraryLayoutTests|LibraryImportTests'` 确认上述差异；用下文同一命令复测。
- [x] 复用 `LibraryCatalog` 和同一个 `Binding<LibraryScope>` 驱动分组栏与窄屏菜单。为现有搜索、排序及多选用例补充分组栏及菜单检查。

### Task 2: 整页导航与续读

**Files:** `ios/VibeReading/App/ReaderScreen.swift`、`ReaderSession.swift`、`LibraryView.swift`、`LibraryRenameView.swift`、`LibraryGroupEditor.swift`、`LibraryBatchView.swift`、`ChapterManager.swift`、`ios/VibeReading/Cards/CardList.swift`、`CardActions.swift`。测试见 `ios/VibeReadingUITests/LibraryJourneyTests.swift`、`ChapterManagementTests.swift`、`ReaderJourneyTests.swift` 及 `ios/VibeReadingTests/LibraryManagementSessionTests.swift`。

- [x] 先更新旧欢迎页与关闭弹窗相关断言，增加整页尺寸检查。空库应有 `book.open`、`library.import`，不应有虚假的续读目标；阅读时应直接可点 `library.open`。检查旧实现仍使用 sheet 及二级入口。
- [x] 让应用在恢复完成后再显示首页，复用一个会话及原生导航。离开阅读前收起选文与键盘并捕获位置，只有成功打开才进入阅读。修正空库、删书、恢复失败和只读打开的返回路径。
- [x] 把管理章节、卡片编辑、书籍改名、管理分组、分组成员、导入结果和批量删除核对放到导航层级里。保留保存中禁用和取消边界，子页错误就地展示。
- [x] 更新 [README](../../../README.md)、[现行产品规格](../../product/mvp-v0.3.md)、[项目状态](../../../PROJECT_STATUS.md)，按相关路径提交应用、测试和文档。

## 审查与回归

- [x] 在 `LibraryOpenTests` 构造「同名同页数但内容不同」的替换文件，确认旧的续读校验会放行。现在两处续读入口共用 `BookLibrary.isCurrent`，校验失败不改历史和会话。加入 `LibrarySessionTests` 的原件修复、草稿与重启用例。
- [x] 在 `ReaderRestorationTests`、`ReaderControllerTests` 中覆盖离开阅读后的末笔、取消、旋转正文页适宽、只读恢复。由窗口中的 `PDFReaderHost` 持有画布，书库内暂停阅读器的计时与交互，删除当前书时清理。按视口锚点所在页保存并计算缩放。
- [x] 两页共用保存重试按钮。给调试样书加一次写入失败的可选参数，在 `LibraryJourneyTests` 检查书库重试后重启、章节管理往返后继续输入。分别记录编译和实际执行结果。
- [x] 对照真机截图修正宽屏工具栏和空库「打开 PDF」标签。新增按钮尺寸断言，覆盖普通字号、最大辅助字号及旋转。
- [x] 核对辅助触控贴在右边时的列表操作。原布局中菜单距边缘只有 32 点。用 `LibraryLayoutTests` 重现，给 `LibraryResults` 的宽列表增加左右留白，窄窗口优先保留书名宽度。原真机用例保留点按「重命名」的步骤，新增菜单边距和可点按检查。
- [x] 在 `ReaderJourneyTests`、`DebugFixture` 和 `LibraryOpenTests` 重现长列表首卡及卡内滚动距离偏移。在 `CardList`、`CardConversation` 中根据实际位置找卡，等容器与卡片坐标一致再校正，手动滚动时停止跟随。检查旋转、打开对话、跨书切换和手动滚动后重新打开侧栏。
- [x] 在 `LibraryJourneyTests` 重现选中新书后键盘重新出现、第一次点「分组」未进入页面，补查普通「完成」返回后搜索词与筛选结果。在 `LibraryView` 进入导入页前保存关键词并结束搜索，`LibraryImportView` 区分「完成」和「选中新书」的返回行为。两条路径均要收起键盘。
- [x] 用系统「文件」实选样本，核对键盘先收起时搜索框与实际筛选是否一致。增加 `testImportDoneRestoresVisibleQueryWhenKeyboardHasAlreadyClosed` 复现与复测，并重走实选原件修复、多选导入、单选新增、批量分组、取消与重启续读。
- [x] 查看一键续读超时的屏幕录像和点按日志。两条草稿测试在输入前先核对系统软键盘与输入框的相对位置，保留草稿、搜索和重启恢复的全部断言，再次在真机运行。

## 验证命令

```sh
swift test --package-path ios --disable-swift-testing
swift test --package-path ios --disable-swift-testing -c release
xcodegen generate --spec ios/project.yml
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath "$PWD/ios/.build/ReaderNext" \
  -jobs 3 CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO build-for-testing
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$PWD/ios/.build/ReaderNext" \
  -jobs 3 CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO build
git diff --check
```

- [x] 两组独立测试零失败，Debug 和 Release 分别显示 `TEST BUILD SUCCEEDED`、`BUILD SUCCEEDED`，Release 不含调试样书。核对中文文档的相对链接。
- [x] 等设备空闲后按[独立安装步骤](../../research/2026-12-21-ipad-library.md#验证方法)用 `xcodebuild test-without-building` 核对 iPad 页面，覆盖搜索、切组、隐藏计数、软键盘、新建分组后取消、批量编辑与删除、导入后勾选新书、分章预览保存、聊天与草稿。见[本次真机记录、修复与复测范围](../../research/2026-12-22-ipad-library-pages.md)。
