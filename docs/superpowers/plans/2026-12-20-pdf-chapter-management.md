# PDF 章节管理 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 读者集中调整本地 PDF 的一级章节，查看完整范围和卡片数，确认后保存并跨次恢复。

**Architecture:** 分章草稿与生效目录分离。BookLibrary 按书保留自动结果并校验独立的修订文件，ReaderSession 成功后更新生效目录。SwiftUI 编辑器只操作草稿。

**Tech Stack:** Swift 6、SwiftUI、PDFKit、XCTest、XcodeGen、Swift Package Manager。

**Spec:** [PDF 章节管理设计](../specs/2026-12-20-pdf-chapter-management-design.md)

## Global Constraints

- 最低 iPadOS 18，一级章节、整页边界、界面页码从 1 起。保留原书、原卡身份、草稿、聊天、附件、墨迹和视口。
- 本次按机主授权在 Mac 运行独立 Swift 测试，使用自制样本、临时文件。iPad 仅无签名构建，不启动模拟器、不覆盖在用的真机版本。

## Review Focus

- 首末页和单页章始终恰好属于一个范围，缺少目录仍可手动切分。
- 空标题、非法页码、同起页或过期的修改不改变已生效目录。
- 跨页附件归原卡，卡片在目录、侧栏、选文和手写选卡中归属一致。
- 保存失败、文件损坏、跨书、旧版数据均不能静默覆盖原文件。
- 取消、重开和恢复自动目录不重载当前 PDF，不清空对话或用户笔迹。

---

### Task 1 · 分章草稿

**文件**　`ios/Package.swift`、`ios/VibeReading/Books/ChapterIndex.swift`、`ios/VibeReading/Books/ChapterDraft.swift`、`ios/VibeReadingTests/Chapters/ChapterDraftTests.swift`。

**接口**　`ChapterDraft(book:)` 持有初始、自动与预览目录。`apply(_:at:)` 校验并按章序号更改标题或起页、拆分、合并。`undo()`、`reset()` 仅操作草稿。

- [x] 先写 `testSplitMoveMergeAndUndo`，在 5 页样本上断言 `XCTAssertEqual(draft.chapters.map(\.pages), [0..<1, 1..<2, 2..<4, 4..<5])`，另测无目录和非法输入。
- [x] 执行 `swift test --package-path ios --filter ChapterDraftTests`，确认旧版缺少草稿能力。
- [x] 用严格递增的起页推导连续范围，加入预览、撤销、自动目录恢复和需核对的书签提示。
- [x] 复跑同一组，要求零失败，核对每次操作全页无遗漏。

### Task 2 · 按书保存与恢复

**文件**　`ios/VibeReading/Books/BookLibrary.swift`、`ios/VibeReading/Books/ChapterStore.swift`、`ios/VibeReadingTests/Chapters/ChapterStoreTests.swift`。复用 `ios/VibeReading/Storage/AtomicFiles.swift`。

**接口**　`Book.automaticChapters` 保留书签结果，`Book.chapters` 提供生效目录。`BookLibrary.saveChapters(_:for:)` 校验草稿与磁盘后返回更新的 Book。

- [x] 先测 `testReopenAndResetKeepSource`，断言 `XCTAssertEqual(try Data(contentsOf: book.url), original)`，另测错误版本、错书、过期和写失败。
- [x] 执行 `swift test --package-path ios --filter ChapterStoreTests` 对照旧实现。
- [x] 完成独立文件的加载、校验、原子提交与恢复自动。拒绝错误数据，不改变阅读存档或 PDF。
- [x] 复跑 `swift test --package-path ios`，核对同内容重导、重开、损坏回退。

### Task 3 · 阅读会话与界面

**文件**　`ios/VibeReading/App/ReaderSession.swift`、`ios/VibeReading/App/ReaderScreen.swift`、`ios/VibeReading/App/ChapterManager.swift`、`ios/VibeReading/App/ChapterEditor.swift`、`ios/VibeReading/Books/ChapterForm.swift`、`ios/VibeReading/Cards/CardList.swift`、`ios/VibeReading/Cards/AttachmentPane.swift`。

**测试**　`ios/VibeReadingTests/Chapters/ChapterFormTests.swift`、`ios/VibeReadingTests/Chapters/ChapterStoreTests.swift`、`ios/VibeReadingTests/ChapterSessionTests.swift`、`ios/VibeReadingUITests/ChapterManagementTests.swift`。原有的 `ChapterIndexTests.swift` 移到 `ios/VibeReadingTests/Chapters/`，让 Mac 和 iPad 共用自动分章用例。

**接口**　`ReaderSession.saveChapters(_:)` 在保存成功后发布新目录。`ChapterManager` 通过「目录与文件 → 管理章节」打开，子页操作返回列表预览。`ChapterForm` 校验页码并计算预览，`Book.chapter(containing:)` 统一查找页面所属章节。

- [x] 先写跨章后卡片、草稿、附件、视口不变的会话测试及隔离样书的取消、预览、保存、重开界面测试。断言 `XCTAssertEqual(session.record.cards, before)`。
- [x] 生成工程并编译测试包，记录旧版接口缺失。按下方命令只做构建。
- [x] 实现管理入口、草稿表单、章节计数、错误和取消处理。目录变化后重新筛选位置与焦点，不重新打开 PDF。
- [x] 重新生成工程，执行 Mac 逻辑测试、iPad 测试包与 Release 构建。核对 `git diff --check` 和文档链接。更新现行规格、README 与 PROJECT_STATUS。
- [x] 2026-12-21 在获准使用的 iPad 上用隔离样书验证分章会话、横屏改页、拆分、预览、撤销、取消、竖屏合并、保存、重启和恢复自动目录。
- [ ] 仍需测量长目录性能，并用实笔核对跨页手写、末笔和套索。

## 验证命令

```sh
swift test --package-path ios
xcodegen generate --spec ios/project.yml
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath "$PWD/ios/.build/ReaderNext" \
  -jobs 3 CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO build-for-testing
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$PWD/ios/.build/ReaderNext" \
  -jobs 3 CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO build
git diff --check
```

两次构建分别应显示 `TEST BUILD SUCCEEDED` 与 `BUILD SUCCEEDED`。后续真机按[本地运行](../../../README.md#本地运行)执行，先与手写工作树整合，确认签名和在用版本。

## 真机走查

以下为完整走查清单。已执行范围和限制见[12 月 21 日真机记录](../../research/2026-12-21-ipad-library.md)。

1. 先用隔离样书执行 `ChapterSessionTests` 和 `ChapterManagementTests`。横屏拆分、撤销、取消、重开，再保存并恢复自动目录。竖屏合并最后一章，核对预览页码和卡片数。
2. 打开有长目录的测试 PDF，放大书页，在章节中段打开「管理章节」。确认自动定位当前章，按当前页拆分，点「预览」核对相邻两章。多次编辑和撤销，检查输入延迟与内存，再点「保存」。阅读页仍停在原处，目录跳转使用新起页。
3. 为一张卡片附上另一页的手写，留一句未发送的追问。修改边界将两页分开。确认卡片只计一次、问答和草稿仍在、手写副本仍能跳到原页。退出重开并恢复自动目录，再核对一次。
4. 连续阅读时把两章交界的两页同时留在屏幕内。上一页仍是当前页时，套索圈选下一页的手写，分别尝试生成新卡、追加、更新。成功后侧栏显示目标卡所属章，不强制跳转 PDF。失败时原章和提取预览应保留。
