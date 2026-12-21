# 书库多选与批量管理 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在现有网格和列表中多选书籍，按组批量归类，确认后整批删除。

**Architecture:** 勾选按书籍身份保存在界面内，提交时校验快照。复用分组的原子保存和删除的中断恢复，用一个操作标识管理整批目录。阅读会话先检查目标集合再提交。

**Tech Stack:** Swift 6、SwiftUI、iPadOS 18、Foundation、PDFKit、PencilKit、XCTest、SwiftPM、XcodeGen。

**Spec:** [书库多选与批量管理](../specs/2026-12-20-library-batch-design.md)

## Global Constraints

- 沿用 iPadOS 18、Swift 6 和本机存储。Mac 独立逻辑测试只用自制 PDF 与临时目录。无签名编译通用 iPad 应用和测试包，不使用 iPad、模拟器或个人书籍。
- 确认前不删书。只处理所选书的本机副本和记录，保留原件与其他书。单书操作保持原有入口。

## Review Focus

- 搜索、切组、切换网格和列表、调整排序后勾选不串书，全选和取消全选仅影响当前结果，隐藏的选择在确认时可见。
- 选中多本书时保留分组差异，新建组、加入和移出只在保存时一次生效，失败或过期时不覆盖已有归属。
- 删除前按确认时的书目逐一核验。同名、缺副本、链接、删后重导或重复请求都不能误删，保留外部原件和未选书。
- 移动中断、书单写满、退出重启和提交后清理受阻时，整批回滚或继续清理，既有单书恢复记录仍能识别。
- 选中当前书或之前的书时，未落盘笔画和保存失败拦住整批删除，提交成功后迟到回调不能重建旧书。

---

### Task 1 · 整批删除与中断恢复

**文件**　修改 `ios/VibeReading/Books/LibraryDeletion.swift`、`ios/VibeReading/Books/LibraryShelf.swift`，新增 `ios/VibeReadingTests/Library/LibraryBatchDeletionTests.swift`。

**接口**　`BookLibrary.delete(_ confirmed: [ShelfBook], purge:) throws -> BookDeletion`。与单书入口共用。一次校验选中书目，保留其余书原顺序和分组。暂移至 `.deleting/<操作标识>.batch/<书籍标识>`，沿用已有提交标识。

- [x] 写 `testBatchRemovesOnlyConfirmedBooksAndKeepsCurrentAndEmptyGroups` 核对剩余书、分组、进度和原件。另测当前书、缺目录、重复目标、链接、过期、取消、写满回滚、重启及清理受阻。
- [x] 运行 `swift test --package-path ios --disable-swift-testing --filter LibraryBatchDeletionTests`，确认旧入口无法接收多本书。
- [x] 实现一次提交、失败恢复、提交后清理及旧格式兼容。检查 `XCTAssertEqual(result.books, [kept])` 与失败时书单和目录内容不变。
- [x] 按下方 Mac 命令验证全部通过，更新交接，按路径提交。

### Task 2 · 阅读会话与笔迹保护

**文件**　修改 `ios/VibeReading/Ink/InkSession.swift`、`ios/VibeReading/Storage/ReaderStore.swift`、`ios/VibeReading/App/ReaderSession.swift`、`ios/VibeReadingTests/Library/LibraryStorageTests.swift`、`ios/VibeReadingTests/LibraryManagementSessionTests.swift`。

**接口**　`InkSession.beginRemoval(of: Set<String>, closingReader: Bool)` 与 `ReaderStore.hasPending(for: Set<String>)` 检查整批。由 `ReaderSession.deleteBooks(_ confirmed: [ShelfBook]) async throws -> BookDeletion` 调用第 1 步。

- [x] 添加 `testBatchRemovalProtectsEverySelectedTokenAndReleasesOnFailure`，验证失败后恢复接收笔迹、成功后拒收所有目标的旧令牌。另测末笔、待保存记录、草稿、当前书及重导。
- [x] 运行 `swift test --package-path ios --disable-swift-testing --filter LibraryStorageTests`，确认缺少批量接口。会话测试仅编译。
- [x] 共用单书保护和清场逻辑，整批成功后才清除对应画布。未选当前书时保持阅读现场和未发送草稿。
- [x] Mac 全套零失败，按下方命令编译通用 Debug 测试包，更新交接并按路径提交。

### Task 3 · 多选与分组保存

**文件**　新增 `ios/VibeReading/Books/LibraryBatch.swift`、`ios/VibeReadingTests/Library/LibraryBatchTests.swift`，修改 `ios/VibeReading/Books/LibraryGroups.swift`。

**接口**　`LibrarySelection` 按身份切换单本和当前结果，解析隐藏数量和供核对的书目。`LibraryGroupEdit.batch` 将所选书和分组改动交给 `LibraryCatalog.applying(_:)`，沿用 `BookLibrary.updateGroups(_:from:)`。

- [x] 写 `testSelectAllOnlyChangesMatchesAndRetainsHiddenBooks`，断言跨搜索和切组的勾选数量、同名短标识、核对顺序及空结果。另测部分归属、未选书、草稿新组、过期与磁盘写失败。
- [x] 运行 `swift test --package-path ios --disable-swift-testing --filter LibraryBatchTests`，确认缺少多选和批量分组能力。
- [x] 实现选择集合与分组改动。加入采用并集，移出采用差集，未改动的组不写入新成员。
- [x] Mac 全套零失败，更新交接并按路径提交。

### Task 4 · 界面接入与交付

**文件**　修改 `ios/VibeReading/App/LibraryView.swift`、`LibraryResults.swift`、`LibraryGroupEditor.swift`，新增同目录的 `LibraryBatchView.swift`。更新 `ios/VibeReadingUITests/LibraryJourneyTests.swift`、使用说明、现行规格和交接。

**接口**　书库「选择」在两种布局复用第 3 步的勾选结果。分组编辑沿用现有编辑页保存流程。删除核对页可逐本滚动，确认时只提交第 2 步接口。

- [x] 先添加 `testBatchDeleteRequiresReviewAndCancelRetainsSelection` 等回归，验证选择与续读互斥、全选、隐藏数量、确认取消、当前书、分组与重启。检查现有应用缺少多选入口。
- [x] 实现书库选择模式、批量分组页和删除确认页。保留排序、搜索、分组和布局，取消操作不写入，失败可再试。
- [x] 同步文档，按下方命令验证，核对产物、链接和 Git 状态，更新交接并提交。
- [x] 完成一次独立审查，复现、处理并回归重要问题。
- [x] 2026-12-21 在获准使用的 iPad 上用隔离样书验证多选、跨筛选保留、分组差异、取消与确认删除、当前书和空书库。
- [ ] 仍需核对窄窗口、旁白、实笔末笔和未发送的草稿。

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

两组 Mac 测试均零失败，Debug 与 Release 分别输出 TEST BUILD SUCCEEDED 和 BUILD SUCCEEDED。检查测试包包含新用例，Release 不含样书、签名材料或测试入口。用临时副本叠加手写和图标改动编译，再核对文档链接。

## 审查与回归记录

2026-12-20 对 `442c6b9..f050df9` 做独立审查。用[批量删除用例](../../../ios/VibeReadingTests/Library/LibraryBatchDeletionTests.swift)复现以下两项问题，修复后均通过。

- 交换选中书和未选书的目录后，原先只比对书单和文件类型，可能清掉未选书。现在[删除前](../../../ios/VibeReading/Books/LibraryDeletion.swift)先核对每本书的副本，复用[封面的文件版本检查](../../../ios/VibeReading/Books/LibraryCover.swift)。旧版或变动的副本核对内容，错位时不移动任何目录。同内容换副本、无版本信息和缺失副本均有覆盖。
- 在书单已提交、暂存目录尚未改名时中断，保留书的页数字段损坏会让整批被错误还原。现在[单独读取删除标识](../../../ios/VibeReading/Books/LibraryShelf.swift)，修复书单时仍保留可读的标识。分别验证直接重启和重写书单后重启。

Mac 常规测试 140/140 通过，书库 121 项、分章 19 项。无签名通用 iPad Debug 测试包、Release 应用、在临时副本叠加手写与图标的 Debug 测试包均编译通过。两份 Debug 测试包都包含 25 条批量与存档用例、12 条书库管理会话用例和 23 条书库界面用例。Release 未打包样书、测试入口或签名材料。

在独立临时目录用 Release 优化重跑 Mac 测试，另加 4 项检查，共 144/144 通过。以下是本次额外检查，未计入常规测试。

1. 导入 96 本自制 PDF，选 64 本含筛选外 32 本。模拟磁盘写满后逐份比对 192 份副本与记录，重试时让清理在中途失败。重启后只保留 32 本和对应记录，96 份原件均未改变。
2. 模拟 12 本书从未移动到全部移完的 13 个提交前中断点，重启后共做 325 次文件比对。
3. 5,000 条合成书目与 40 个分组，执行 120 次筛选与勾选。对最终选中的 4,296 本应用不同分组操作，逐组核对全体成员。
4. 切换三种排序及正反方向，核对同名、置顶、隐藏项及全选范围。轮流只改变确认单内 4 本书中一本的 `entryID`，4 次均拒绝整批删除。

沿用单窗口，若开放多窗口需再验证并发修改和旧确认。批量分组显示数量和各组归属，逐本清单只在删除前显示。若担心筛选外的书，可取消分组回到书库核对。删空书库时沿用清空搜索词的行为。后续可将只改变 `entryID` 的检查纳入常规回归，补齐辅助字号下的菜单操作和勾选中切换排序的界面自动化。

## 真机走查

以下为完整走查清单。已执行范围和限制见[12 月 21 日真机记录](../../research/2026-12-21-ipad-library.md)。

用 `-vr-fixture fresh -vr-library` 建隔离书库，再导入自制 PDF。搜索后全选、切组再勾选，核对数量、取消全选范围及两种布局。批量修改部分分组、新建、取消、重开检查。先取消删除再确认，覆盖同名、隐藏项、正在读和清空书库。核对未选书对话、当前草稿、手写末笔、键盘、窄窗口、最大辅助字号和旁白。用 `-vr-fixture resume` 检查重启。
