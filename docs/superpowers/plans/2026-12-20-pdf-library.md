# 本机 PDF 书库 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 打开「目录与文件 → 书库」，按最近阅读查看书名和页码，点书恢复各自进度，换书失败保留当前书。

**Architecture:** BookLibrary 管理书目与当前书，按需从阅读记录读取页码。ReaderSession 统一导入和换书保护，SwiftUI 提供入口、书目、空状态和失败反馈。

**Tech Stack:** Swift 6、SwiftUI、PDFKit、XCTest、SwiftPM、XcodeGen。

**Spec:** [本机 PDF 书库设计](../specs/2026-12-20-pdf-library-design.md)

## Global Constraints

- 最低 iPadOS 18。复用已有内容标识和本机书籍目录，保留原书、分章、卡片、会话、位置和手写。页码从 1 起。
- 用自制样书运行 Mac 独立 Swift 测试。iPad 应用与测试包只编译，不安装，不使用模拟器。

## Review Focus

- 同名不同内容必须分开，同内容改名重导只留一条，原有进度仍可恢复。
- 旧版仅保存当前书名或当前指针损坏时，仍可进入书库找回其他本地 PDF。
- 无效标识、链接到库外的目录、缺失或被替换的副本不能让读者打开错书或改变当前书。
- 当前书未保存、写入失败、连续点击或取消时，不能丢失旧书数据、误记阅读顺序。
- 跨书恢复后位置、手写、修订目录和卡片不串书，点当前书不重载 PDF 或关闭对话。

---

### Task 1 · 本地书单和旧版兼容

**文件**　修改 `ios/VibeReading/Books/BookLibrary.swift`、`ios/Package.swift`，新增 `ios/VibeReading/Books/LibraryShelf.swift` 和 `ios/VibeReadingTests/Library/LibraryShelfTests.swift`。

**接口**　`BookLibrary.shelf() throws -> [ShelfBook]` 按最近成功打开排序。`progress(for:) -> ShelfProgress` 从现有记录取页码，区分新书、不可用或未知位置。

- [x] 编写 `testRecentsSurviveRestartAndRenamedImport`，断言 `XCTAssertEqual(books.map(\.title), ["新书名", "第二本"])`。另测旧目录找回、空库、缺页码、同名文件和错误指针。
- [x] 跑 `swift test --package-path ios --filter LibraryShelfTests`，确认现有实现缺少书目和进度接口。
- [x] 扩展现有当前书文件，保留旧字段，回收旧版书名，校验目录和文件身份。按需读取进度，不写入 PDF 或批注。
- [x] 复跑书单和原有分章测试，要求零失败。更新交接后仅提交本步文件。

### Task 2 · 按书打开与换书保护

**文件**　修改 `ios/VibeReading/Books/BookLibrary.swift`、`ios/VibeReading/Books/LibraryShelf.swift`、`ios/VibeReading/App/ReaderSession.swift`，新增 `ios/VibeReadingTests/Library/LibraryOpenTests.swift`、`ios/VibeReadingTests/LibrarySessionTests.swift`。

**接口**　`BookLibrary.open(id:) async throws -> Book` 校验已导入的本地副本后更新当前书。阅读会话通过 `ReaderSession.open(_:allowReadOnly:)` 调用 `BookLibrary.open(_:allowReadOnly:loadRecord:)`，让点书和重新导入共用保存、恢复和只读保护。

- [x] 写 `testOpenFailureKeepsCurrentAndRecents`，断言 `XCTAssertEqual(try Data(contentsOf: marker), before)`，覆盖改写副本、缺文件、无效标识、取消和模拟写满。另测来回切书后的分章与进度。
- [x] 写会话测试，检查换书、未保存阻止、点当前书、跨书手写与卡片隔离。先跑 `swift test --package-path ios --filter LibraryOpenTests` 并编译测试包，确认缺少新接口。
- [x] 实现统一的换书流程。成功后更新最近阅读，失败时保留当前书的选择、阅读状态和磁盘指针。
- [x] 复跑 `swift test --package-path ios` 并无签名编译 Debug 测试包。更新交接，提交换书实现与测试。

### Task 3 · 书库界面及交付

**文件**　修改 `ios/VibeReading/App/ReaderScreen.swift`、`ios/Fixtures/DebugFixture.swift`、`ios/VibeReading/Books/LibraryShelf.swift`、`ios/VibeReadingTests/Library/LibraryShelfTests.swift`、`ios/VibeReadingTests/Library/LibraryOpenTests.swift`、`README.md`、`docs/product/mvp-v0.3.md`、`PROJECT_STATUS.md`，新增 `ios/VibeReading/App/LibraryView.swift` 和 `ios/VibeReadingUITests/LibraryJourneyTests.swift`。

**接口**　`LibraryView(session:)` 展示本地书目，复用上两步的进度与换书接口。Debug 测试使用独立的临时样本目录。

- [x] 写界面用例，验证「书库」入口、当前页码、切书、重开、失败保留、空状态与导入入口。用 `XCTAssertTrue(app.buttons["library.open"].waitForExistence(timeout: 6))` 检查入口。
- [x] 接入书库、最近阅读和导入。当前书可直接返回。操作中防止重复打开，失败信息在当前界面可见。
- [x] 更新规格、使用说明及真机走查步骤。执行下列全部命令，复查文档链接及发布包内容。
- [x] 更新交接并提交本步文件。
- [x] 完成独立代码审查和必要的回归。核对链接目录、越界页码、重导只读选择、同名长标题及读取记录期间副本被替换的情况。存储检查涉及 `ios/VibeReading/Storage/AtomicFiles.swift`、`ios/VibeReading/Storage/ReaderStore.swift`、`ios/VibeReading/Books/ChapterStore.swift`。
- [x] 2026-12-21 在获准使用的 iPad 上用隔离样书验证空书库、切书续读、卡片列表位置、缺失副本、损坏记录的取消与只读打开。
- [ ] 仍需核对实笔、长书单、大文件切换和连续操作耗时。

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

Mac 逻辑测试须为零失败。两次构建应显示 `TEST BUILD SUCCEEDED` 和 `BUILD SUCCEEDED`，不计为真机运行。

## 真机走查

以下为完整走查清单。已执行范围和限制见[12 月 21 日真机记录](../../research/2026-12-21-ipad-library.md)。

运行 `LibrarySessionTests` 和 `LibraryJourneyTests`。调试参数只用隔离目录，手动导入另用自制样书。

1. 用 `-vr-fixture fresh -vr-empty-library` 从欢迎页进空书库。取消「导入 PDF」应留在书库。导入两本同名但不同内容的文件，确认列表可区分，改名重导相同内容只更新原条目。
2. 用 `-vr-fixture fresh -vr-library` 查看「滑动窗口」和「第二本样书」。当前书跟随阅读器页码，另一册从第 3 页继续。切换并用 `-vr-fixture resume` 重启，核对最近阅读顺序和位置。
3. 逐书调整缩放、目录、卡片与草稿，在相同页码写不同笔迹。来回切换检查各自记录。点「正在读」应留在原对话。另用两书样例追加 `-vr-prior-highlights`，核对两本书的首章范围相同时，长列表仍能回到原卡。
4. 分别在两书样例后加 `-vr-missing-copy`、`-vr-damaged-record`。核对缺副本时保留当前书，记录损坏时可取消或只读打开。当前书保存失败时先重试，再切换。检查横竖屏、大字号和连续点击，记录实际耗时与失败提示。
5. 直接导入和书库重导同一份损坏记录的样书，分别取消、只读打开并重启，检查异常记录没有被覆盖。实笔抬起后立即换书，核对末笔回到原书原页且保存完成前不会显示已保存。
