# 书库重命名与确认删除 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在书库重命名或确认删除书籍，保护原始 PDF、其他书和仍在阅读的现场。

**Architecture:** BookLibrary 管理按内容标识的书名与本机目录，ReaderSession 负责保存与关闭现场。SwiftUI 的书目菜单提供编辑和确认，读者点行仍可续读。

**Tech Stack:** iPadOS 18、Swift 6、SwiftUI、PDFKit、XCTest、SwiftPM、XcodeGen。

**Spec:** [书库重命名与确认删除设计](../specs/2026-12-20-library-management-design.md)

## Global Constraints

- 删除前显示书名和影响范围，明确「此操作无法撤销」。确认后删除本机 PDF 副本和全部记录，原始 PDF 不受影响。
- Mac 独立逻辑测试只用自制 PDF 及临时目录。iPad 应用和测试包只编译，不使用模拟器，不安装或运行真机应用。

## Review Focus

- 手动书名在重导、换书和重启后保留，重命名旧书或同名书不改变身份及阅读顺序。
- 取消、同名书的操作、过期目标和重复点击不能误删一书或把另一书打开。
- 缺副本、目录链接、存储写满和进程中断时，其他书与原始文件不受影响，重开无幽灵书。
- 迟到的笔迹、会话或保存重试不能把已删记录写回，也不能破坏既有换书后的末笔归页。
- 删当前书或最后一本保持书库可用，重开不乱跳，重导从新书开始，删其他书保留阅读现场。

---

### Task 1 · 按内容标识保存手动书名

**文件**　修改 `ios/VibeReading/Books/BookLibrary.swift`、`ios/VibeReading/Books/LibraryShelf.swift`，新增 `ios/VibeReadingTests/Library/LibraryRenameTests.swift`。

**接口**　`BookLibrary.rename(_:to:) throws -> [ShelfBook]` 校验展示时的 ShelfBook 并原子保存新书单。手动命名标记随条目保存，允许没有当前书的书库。

- [x] 用 `testRenamePreservesPositionOrderAndTitleAcrossReimport` 断言 `XCTAssertEqual(reopened.title, "我的笔记")`。另测空名、旧版、重名、过期目标、写失败和无当前书。
- [x] 跑 `swift test --package-path ios --disable-swift-testing --filter LibraryRenameTests`，确认现有书名不能持久覆盖重导文件名。
- [x] 实现书名校验、旧版兼容、按书更新及重导保留，保持原有文件名去重测试。
- [x] 复跑 Mac 全套，要求零失败。更新交接，提交本步代码、测试、设计和计划。

### Task 2 · 整书删除及失败恢复

**文件**　新增 `ios/VibeReading/Books/LibraryDeletion.swift`、`ios/VibeReadingTests/Library/LibraryDeletionTests.swift`，复用并修改 BookLibrary 和 LibraryShelf。

**接口**　`BookLibrary.delete(_:)` 接收确认时的 ShelfBook，使用上步书单格式并返回删除后书单。删除当前书清空当前指针，禁止以另一书替代。

- [x] 写 `testDeleteRemovesOnlyConfirmedBookAndReimportStartsClean`，核对副本、分章、阅读记录和笔迹都消失，原件和同名书逐字节不变。另测最后一本、缺文件、损坏指针、目录链接、过期选择、取消、写满回滚与中断恢复。
- [x] 跑 `swift test --package-path ios --disable-swift-testing --filter LibraryDeletionTests`，确认缺少整书删除与恢复能力。
- [x] 实现校验、临时移位、书单原子提交、失败回滚和重启清理。确认旧书扫描不会复活已删书。
- [x] 复跑 Mac 全套，要求零失败。更新交接并仅提交本步改动。

### Task 3 · 会话保护与书库操作

**文件**　修改 `ios/VibeReading/App/ReaderSession.swift`、`ios/VibeReading/App/ReaderScreen.swift`、`ios/VibeReading/App/LibraryView.swift`、`ios/VibeReading/Ink/InkSession.swift`、`ios/VibeReading/Reader/PageOverlayProvider.swift` 和 `ios/VibeReading/Storage/ReaderStore.swift`。调整 `Books/BookLibrary.swift`、`Books/LibraryShelf.swift` 的提示。新增 `ios/VibeReadingTests/LibraryManagementSessionTests.swift`，扩展 `ios/VibeReadingUITests/LibraryJourneyTests.swift`。同步 README、现行规格、设计和交接。

**接口**　`ReaderSession.renameBook(_:to:)` 和 `deleteBook(_:)` 调用前两步接口，界面按结果更新原列表。未确认的目标只保存在界面状态中。

- [x] 写 iPad 会话和界面用例覆盖改名保留对话、同名、取消与确认、当前书、最后一本、保存失败、迟到墨迹和重启。先构建测试包确认接口缺失，仅编译。
- [x] 实现删除前保存与旧回调隔离，改名只更新当前书名，删除后维持书库展示。
- [x] 接入每行「⋯」与弹窗，保持点行续读，失败可见且能重试。更新说明与规格。
- [x] 执行下列验证并检查发布包、文档链接及临时副本兼容编译，更新交接并提交。
- [x] 进行一次独立代码审查，修正重要问题并回归。
- [x] 2026-12-21 在获准使用的 iPad 上用隔离样书验证重命名、同名标识、删除确认与取消、当前书和空书库、重启。
- [ ] 仍需核对极长书名、大字号、刚抬笔就删除以及末笔保存情况。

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

Mac 两组逻辑测试须零失败。通用设备构建应显示 `TEST BUILD SUCCEEDED`、`BUILD SUCCEEDED`。核对发布包未包含样书、设备签名与测试包，另在临时副本叠加手写与图标改动编译。

## 审查与回归记录

独立审查后，扩展 [SwiftPM 包](../../../ios/Package.swift)，在 Mac 直接编译应用的存档、卡片数据和笔迹队列。新增[书籍目录与末笔回归](../../../ios/VibeReadingTests/Library/LibraryStorageTests.swift)，扩展[清理失败回归](../../../ios/VibeReadingTests/Library/LibraryDeletionTests.swift)。三个用例先失败后通过，覆盖目录未回滚时自动保存和重试、销毁阅读器前上一册的末笔、上一次清理失败时这本书仍保留。书库 38 项与分章 19 项共 57 项通过。

无签名 Debug 测试包和 Release 应用均编译通过。临时副本叠加手写、调试样例和图标改动后编译通过。8 项新会话测试、3 项新界面测试及已有的换书末笔场景只编译。Mac 不验证实际手势和显示。

## 真机走查

以下为完整走查清单。已执行范围和限制见[12 月 21 日真机记录](../../research/2026-12-21-ipad-library.md)。

用 `-vr-fixture fresh -vr-library` 隔离样书。横竖屏和大字号检查「⋯」与点行不冲突，长书名、重名短标识和确认文案可辨。打开对话后分别改名、取消删除、删除另一本书，核对原卡、位置及手写。删除当前书后再删至空库，用 `-vr-fixture resume` 重启。只用自行生成的样书验证重导全新、未保存保护、末笔归页和异常提示。
