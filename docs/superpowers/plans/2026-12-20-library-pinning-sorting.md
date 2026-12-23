# 书库置顶与排序 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让读者置顶常用书，并按书名、最近阅读时间、首次导入时间正反排序。

**Architecture:** 书单保留成功打开顺序，原子保存每本书的置顶和导入时间。LibraryCatalog 先筛选后排序，SwiftUI 共用结果。排序偏好与书单分开保存。

**Tech Stack:** Swift 6、SwiftUI、iPadOS 18、Foundation、XCTest、SwiftPM、XcodeGen。

**Spec:** [书库置顶与排序](../specs/2026-12-20-library-pinning-sorting-design.md)

## Global Constraints

- 仅整理书库，不改原始 PDF、卡片、对话、进度、目录或手写。
- Mac 用临时目录和合成样书验证，应用和测试包只做无签名通用编译。iPad 留给手写走查，不使用真机或模拟器。

## Review Focus

- 重读、改名、修复副本、重导同一 PDF 都保留首次导入时间与置顶，删除后重导干净。
- 旧书缺少字段、局部损坏、缺副本或目录链接时仍能读书单，不给旧书伪造新的导入时间。
- 置顶成功、写入失败或旧操作迟到，都不可换书、打乱阅读历史、丢分组或覆盖其他书的记录。
- 同名、中英文数字、日期相同或未知、搜索与分组交集下，正反排序都要置顶优先且次序稳定。
- 两种布局和窄窗口内可分辨置顶与正在读，排序偏好跨次保留，调试样书和个人书库互不影响。

---

### Task 1 · 保存置顶和首次导入时间

**文件**　修改 `ios/VibeReading/Books/LibraryShelf.swift` 和 `ios/VibeReading/Books/BookLibrary.swift`，新增 `ios/VibeReadingTests/Library/LibraryPinningTests.swift`。

**接口**　`ShelfBook.isPinned: Bool`、`importedAt: Date?` 和 `BookLibrary.setPinned(_ pinned: Bool, for item: ShelfBook) throws -> [ShelfBook]`。返回原始最近阅读顺序。

- [x] 写 `testPinSurvivesRenameReopenAndReimportWithoutChangingFirstImport`，验证位置、首次导入时间、分组和进度不变。覆盖旧书、异常字段、失败、陈旧操作、删除后重导和无当前书。
- [x] 运行 `swift test --package-path ios --disable-swift-testing --filter LibraryPinningTests`，确认缺少置顶接口和字段。
- [x] 新书首次安装记时间。旧书从安全的本机目录创建时间补排，无可用信息保持未知。置顶走既有快照校验与原子写入，打开和重导沿用原字段。
- [x] 复跑 Mac 全套并核对零失败，更新交接，按路径提交实现、测试、计划与设计。

### Task 2 · 筛选与排序

**文件**　新增 `ios/VibeReading/Books/LibrarySort.swift` 和 `ios/VibeReadingTests/Library/LibrarySortTests.swift`，修改 `ios/VibeReading/Books/LibraryGroups.swift`、`ios/VibeReading/Books/LibraryLayout.swift`。

**接口**　`LibrarySort` 包含 `field`（recent、title、imported）、`reversed` 和 `preferenceKey(for:)`。扩展 `LibraryCatalog.visible(in:matching:sort:) -> [ShelfBook]`，默认最近阅读优先，先用已有搜索与分组，再按第 1 步字段排序。

- [x] 写 `testPinsFollowEachSortInBothDirections`，核对置顶与普通书各自六种顺序。另测数字、同名与日期并列、未知时间、搜索分组、偏好隔离和不改原书单。
- [x] 运行 `swift test --package-path ios --disable-swift-testing --filter LibrarySortTests`，确认缺少排序支持。
- [x] 按确认规则实现，书名用本地化自然比较，同名和同一时刻按稳定身份区分，未知时间在各自区段末尾。复用布局偏好的隔离规则。
- [x] 复跑 Mac 全套并核对零失败，更新交接并按路径提交。

### Task 3 · 书库菜单与回归

**文件**　修改 `ios/VibeReading/App/LibraryView.swift`、`LibraryResults.swift`、`LibraryGroupEditor.swift`，以及 `ios/VibeReadingUITests/LibraryJourneyTests.swift` 和 `ios/VibeReadingTests/LibraryManagementSessionTests.swift`。同步使用说明、现行规格和交接。

**接口**　`LibraryView(session:)` 以 `@AppStorage` 记住第 2 步的排序。网格、列表和组内选书共用排序。点书旁菜单调用第 1 步接口，写入成功后才更新界面。

- [x] 写 `testPinsAndSortingKeepReaderAndSurviveRelaunch` 等界面和会话回归，覆盖切换布局、搜索分组、置顶和取消、重启、当前书、对话草稿和写失败。iPad 专用用例只编译。
- [x] 接入排序菜单、方向选择、置顶标记和旁白，保持点书、书籍菜单和续读目标独立。补充窄窗口和大字号走查。
- [x] 同步文档，运行下列验证，核对产物和文档链接，更新交接并提交。
- [x] 独立审查全部改动，按影响处理并回归。
- [x] 2026-12-21 在获准使用的 iPad 上用隔离样书验证多本置顶、三种排序和方向、搜索与分组内的顺序、重启偏好。
- [ ] 仍需核对窄窗口、大字号、旁白及实际笔迹。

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

两组 Mac 测试零失败。无签名 Debug 与 Release 输出对应的 BUILD SUCCEEDED，Debug 包含新测试，Release 无样书或测试入口。另在独立副本叠加手写与图标改动编译。

## 审查与回归记录

独立审查范围为 `d19d77b..330d6e6`。在[置顶测试](../../../ios/VibeReadingTests/Library/LibraryPinningTests.swift)中新增 3 条回归，修复前均失败，修复后均通过。

- 旧书只有当前书指针或缺少首次导入时间，且整册目录丢失时，先读取原记录再创建目录。重导、写满后重试、置顶和重启后均保留未知时间。回滚只移除这次放入的副本和新建的空目录，并核对已有阅读记录的内容。
- 当前书仍在最近列表但位置错乱时，将原书目移到首位。置顶另一册再重启，仍保留当前书的置顶、首次导入时间、手动改名和记录标识。

Mac 独立测试 98 项书库、19 项分章全部通过。临时 Release 副本增加两项压力测试，共 119/119 通过。用 72 本自制 PDF 做 180 轮操作，逐项核对搜索与分组下的 1,080 组排序结果，144 份副本和阅读记录的内容保持不变。另核对 5,000 个带数字的书名及置顶顺序。

无签名通用 iPad Debug 测试包、Release 应用，以及临时叠加原工作树手写与图标的 Debug 测试包均编译通过。两份测试包均包含 17 条置顶和排序逻辑用例、新增会话用例与 19 条书库界面用例。iPad 会话和界面用例仅编译。未使用 iPad、模拟器或个人书籍。

## 真机走查

以下为完整走查清单。已执行范围和限制见[12 月 21 日真机记录](../../research/2026-12-21-ipad-library.md)。

用 `-vr-fixture fresh -vr-library` 建隔离书库，再导入多份自制 PDF。分别在网格和列表中置顶多本、取消置顶、改名、搜索和切组，逐项切换三种排序和方向。核对同名短标识、当前书、窄窗口、最大辅助字号、键盘和旁白。用 `-vr-fixture resume` 检查重启偏好、阅读位置、对话和笔迹。
