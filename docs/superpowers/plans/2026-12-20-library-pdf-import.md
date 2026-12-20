# 书库批量导入 PDF Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在书库一次选择多份 PDF，跳过已有和本批重复的书，逐份反馈结果。

**Architecture:** 在已有 BookLibrary 内完成校验与逐书提交，保留原来的打开流程。SwiftUI 调用批量入口并展示进度、停止和可滚动的明细。

**Tech Stack:** iPadOS 18、Swift 6、SwiftUI、PDFKit、Foundation、XCTest、SwiftPM、XcodeGen。

**Spec:** [书库批量导入 PDF](../specs/2026-12-20-library-pdf-import-design.md)

## Global Constraints

- 批量入库不打开书、不改启动续读目标。原始 PDF 始终保留。
- Mac 独立逻辑测试只用自制 PDF 和临时目录。只编译无签名通用 iPad 应用和测试包，不用真机或模拟器。

## Review Focus

- 库内重复、同批重复、换名副本与同名不同内容能区分。不覆盖进度、笔迹、显示名、置顶和分组。
- 空库首次导入不创建在读目标，已在读时续读目标与正在写的草稿保持不变，未读书不挤到阅读历史前面。
- 旧版未登记的副本、缺失或错位的副本及异常链接都不被覆盖。书单损坏时保留可恢复的数据。
- 文件受限、损坏、无法访问或书单写满时，其余可用文件能继续。失败不留下幽灵书，同批再次选择可成功。
- 取消文件选择不写入，处理中停止保留已提交的书。每份文件只算一次，汇总和原因对应，筛选不误导读者。

---

### Task 1 · 独立入库与已有书保护

**文件**　新增 `ios/VibeReading/Books/LibraryImport.swift`、`ios/VibeReadingTests/Library/LibraryImportTests.swift`。修改 `ios/VibeReading/Books/BookLibrary.swift`、`ios/VibeReading/Books/LibraryShelf.swift`，与 `ios/VibeReading/Books/LibraryDeletion.swift` 共用副本身份核对。

**接口**　`BookLibrary.importPDFs(_ files: [URL]) -> LibraryImportReport` 在同一 actor 内按顺序操作。报告以 `entries` 保存各份文件的 `fileName` 和 `outcome`。

- [x] 先写 `testImportAddsOnlyNewBooksWithoutChangingTheReaderOrExistingMetadata`。给旧书加分组、置顶和阅读记录后导入重名书与改名副本。断言 `XCTAssertEqual(after.books.prefix(2), before.books[...])`、`XCTAssertEqual(current?.id, active.id)`，并核对旧文件。另测空库、旧版、错位、链接和写入失败。
- [x] 运行 `swift test --package-path ios --disable-swift-testing --filter LibraryImportTests`，确认缺少独立入库入口。
- [x] 复用文件协调、内容标识和 PDF 检查。先看全库登记的书和旧文件，再写入新书。每份独立提交，写失败只回退本份新增文件。同批仅成功加入后才算重复。
- [x] 复跑定向测试和下方 Mac 全套，均零失败。更新交接并按路径提交。

### Task 2 · 进度、停止和结果

**文件**　修改 `ios/VibeReading/Books/LibraryImport.swift` 和 `ios/VibeReadingTests/Library/LibraryImportTests.swift`。

**接口**　扩展第 1 步入口为 `importPDFs(_ files: [URL], progress: @Sendable (LibraryImportProgress) -> Void = { _ in }) -> LibraryImportReport`。报告提供 `summary`、`importedIDs` 和按结果分组的文件明细。

- [x] 写 `testMixedReportCountsEveryFileOnceAndExplainsSkippedFiles`，断言 `XCTAssertEqual(report.summary, "导入 2 本 · 跳过 2 份 · 失败 1 份")`。另测全部重复、加密、无效输入、写满重试、停止与重启、空选择。
- [x] 运行第 1 步的定向命令，确认缺少进度或明细。
- [x] 逐份通知进度，检查任务取消。按成功、重复、失败、未处理分类，保留来源文件名和原因，省略完整路径。
- [x] 复跑定向和全套测试，零失败。更新交接并按路径提交。

### Task 3 · 文件选择与结果界面

**文件**　修改 `ios/VibeReading/App/LibraryView.swift`，新增 `ios/VibeReading/App/LibraryImportView.swift` 和 `ios/Fixtures/LibraryImportFixture.swift`。更新 `ios/VibeReadingUITests/LibraryJourneyTests.swift`、`ios/VibeReadingTests/LibraryManagementSessionTests.swift`、README、产品规格及交接。

**接口**　用第 2 步的结果驱动进度和结果界面，保存完成后刷新现有书库，不调用切书操作。

- [ ] 先写 `testLibraryImportPreservesOpenConversationAndDraft` 和书库界面回归，核对 `XCTAssertEqual(session.book?.id, currentID)`、`XCTAssertTrue(app.staticTexts["library.import.summary"].exists)`、重复与失败原因、空库与重启。检查现有应用无新入口。
- [ ] 书库文件选择器开启多选。进度页可停止，结果页能逐项查看，空选择和选择器取消不提示错误。保留阅读页与欢迎页直接打开功能。样书只在显式调试参数和隔离目录下启用。
- [ ] 更新文档，执行验证命令，核对测试包符号和 Release 内容、临时副本叠加手写与图标编译、链接和 Git 状态。更新交接，按路径提交。
- [ ] 完成一次独立审查，复现和修正重要发现，运行回归。
- [ ] 真机另行验证，iPad 继续留给手写走查。

## 验证命令

```sh
swift test --package-path ios --disable-swift-testing
xcodegen generate --spec ios/project.yml
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath "$PWD/ios/.build/ReaderNext" \
  -jobs 3 CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO build-for-testing
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$PWD/ios/.build/ReaderNext" \
  -jobs 3 CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO build
git diff --check
```

核对 Mac 两组均无失败，通用 Debug 和 Release 分别输出 TEST BUILD SUCCEEDED 和 BUILD SUCCEEDED。测试包应包含新增用例，Release 不含样书、测试参数和签名材料。

## 真机走查（未执行）

在隔离书库从系统「文件」中选择一份及多份 PDF，覆盖不同目录同名、同一文件改名、云端下载、权限失败、受保护和损坏文件。核对取消、停止、混合结果、再次导入、重启、搜索、分组和阅读中的对话与手写。检查分屏、最大辅助字号和旁白。
