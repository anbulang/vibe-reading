# 书名搜索与分组管理 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在本机书库里按当前书名查找、按分组筛选和整理书，保持原有续读与整书删除边界。

**Architecture:** 检索使用内存书目。BookLibrary 在一个书单文件内原子保存组名和成员。SwiftUI 书库保留当前筛选，分组编辑以本地草稿提交。

**Tech Stack:** iPadOS 18、Swift 6、SwiftUI、PDFKit、XcodeGen、SwiftPM 和 XCTest。

**Spec:** [书名搜索与分组管理设计](../specs/2026-12-20-library-search-groups-design.md)

## Global Constraints

- 删除分组必须确认，只解散这个组，保留所有书籍、其他分组、进度、目录、卡片、会话和手写。
- Mac 逻辑测试只用自制 PDF 和临时目录。iPad 继续留给手写走查，无签名编译应用和测试包，不使用模拟器，不在设备上安装或运行。

## Review Focus

- 同名异书、长书名和手动改名后，筛选与分组按书籍身份区分，短标识和最近阅读顺序保持稳定。
- 空查询、未分组、空组、无匹配和最后一本删除后仍可返回全部、管理分组或导入。
- 旧书单、缺失副本、重导和删除中断恢复不会丢分组、错开书或重新挂回已删归类。
- 过期编辑、重复提交、取消、存储写满或异常链接不能覆盖其他分组、书目和阅读记录。
- 搜索中勾选、变更组名和确认删组不丢未显示的选择，不误删书或关闭当前阅读会话。

---

### Task 1 · 本机书名搜索

**文件**　新增 `ios/VibeReading/Books/LibrarySearch.swift` 和 `ios/VibeReadingTests/Library/LibrarySearchTests.swift`。

**接口**　`LibrarySearch.init(_ text: String)`、`isEmpty`、`filter(_ books: [ShelfBook]) -> [ShelfBook]`。只读当前显示书名，保留身份及顺序。

- [x] 写 `testMixedTitleTokensMatchInAnyOrder`，查「窗口 ai」命中「ＡＩ 与滑动窗口」且不命中「AI 资料」。另测空白、无结果、重名、改名和不可用副本。
- [x] 跑 `swift test --package-path ios --disable-swift-testing --filter LibrarySearchTests`，确认缺少搜索能力。
- [x] 用 Foundation 处理大小写、宽度和空白分词。验证每个词都出现在书名中，不匹配书籍 ID 与分组名。
- [x] 复跑 Mac 全套，要求零失败，更新交接，提交本步代码、测试、设计和计划。

### Task 2 · 分组归属与存储

**文件**　新增 `ios/VibeReading/Books/LibraryGroups.swift` 和 `ios/VibeReadingTests/Library/LibraryGroupTests.swift`，修改 `ios/VibeReading/Books/LibraryShelf.swift`，复用 `ios/VibeReading/Books/BookLibrary.swift` 的目录创建逻辑，检查 `ios/VibeReading/Books/LibraryDeletion.swift` 两条提交路径。

**接口**　`LibraryCatalog` 统一提供书籍、分组和按 `LibraryScope` 与 `LibrarySearch` 取交集的结果。由 `BookLibrary.catalog()` 获取，`updateGroups(_:from:)` 接收 `LibraryGroupEdit` 及原快照，成功返回最新书单。保留原有 `shelf()` 接口。

- [x] 写 `testGroupLifecycleKeepsTitlesOrderAndRecords` 与筛选测试。验证空组、同名、归类与取消、改组名、移出、删除、旧书单、缺副本、重导和重启。另测写满、过期、异常路径、删除回滚和清理恢复。
- [x] 跑 `swift test --package-path ios --disable-swift-testing --filter LibraryGroupTests` 确认缺少分组管理。
- [x] 按稳定标识维护组名和成员。旧书单默认无组，分组与最近阅读、正在读及删除恢复标识同存。改名和续读保留归属，整书删除同时移除成员。组编辑不打开或移动 PDF。
- [x] 复跑 Mac 全套，要求零失败，更新交接并按路径提交。

### Task 3 · 接入书库、分组管理和回归

**文件**　修改 `ios/VibeReading/App/LibraryView.swift`、`ios/VibeReadingUITests/LibraryJourneyTests.swift`，新增 `ios/VibeReading/App/LibraryGroupEditor.swift`。在 `LibraryGroups.swift` 保存时剔除未勾选的新组，用 `LibraryGroupTests.swift` 与 `LibrarySearchTests.swift` 核对草稿和混合书名。同步 README、现行产品规格和交接。

**接口**　沿用 `LibraryView(session:)`。搜索和筛选只改变可见行。书籍与分组编辑只在成功后替换书库快照。

- [x] 先补搜索、组合筛选、勾选、重名、取消、确认删组及重启的界面测试。用下列通用设备命令只编译，界面交互留待实机。
- [x] 接入搜索框、分组切换、管理入口和各类空状态。原有点书、导入、书名和删除菜单可用，同名标识来自全库。
- [x] 在书目菜单设置分组，在分组管理中编辑成员。确认删组明确保留书籍和笔记。检查取消、写入失败、保存中的重复操作和可访问标签。
- [x] 同步文档，运行全部验证，核对发布包及临时副本兼容编译，更新交接并提交。
- [x] 整体独立审查并修复重要问题，再次回归。
- [x] 2026-12-21 在获准使用的 iPad 上用隔离样书验证搜索、跨筛选保留勾选、同名标识、分组增改删和重启。
- [ ] 仍需核对长组名、混合书名、大字号、旁白及实笔。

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

核对两组 XCTest 零失败，测试包与应用分别出现 `TEST BUILD SUCCEEDED`、`BUILD SUCCEEDED`。核对 Release 仅 iPad、无调试样书、测试包或签名材料。在临时副本叠加手写和图标代码编译。验证文档链接和 Git 范围。

## 审查与回归记录

独立审查覆盖 `2690e3a..a84fcd2`。两处边界情况会使读者选错组，或让重新导入的书出现在已解除的分组里。均先在 [LibraryGroupTests.swift](../../../ios/VibeReadingTests/Library/LibraryGroupTests.swift) 复现后修正。

- `testPastedInvisibleEdgesCannotDisguiseSystemOrExistingGroupNames` 验证粘贴时带入的首尾隐形字符无法绕过重名和保留名称检查。合法的组合表情保留。
- `testOrphanedIDInDamagedGroupCannotAttachOnFreshImport` 验证仅保留在损坏分组中的书籍标识无法恢复旧归属。导入前按原书单核对分组，同时保留仍在书单中的缺副本书籍。

Mac 独立测试共 76 项通过，其中书库 57 项、分章 19 项。临时 Release 副本另做两项扩展验证，未计入项目测试数。

- 96 本自制 PDF、12 个分组、240 轮交错操作和重读。覆盖批量修改、重命名、切书、重导、清理中断、写满和过期提交。逐次核对书单、当前书和归属，最后逐字节比较原件、副本和保留的 72 份阅读记录。
- 5,000 条模拟书目、40 个交叠分组。核对同名书短标识、倒序后的稳定性及多词搜索与分组的交集。短标识只要求在同名书之间可区分。

无签名通用 iPad 测试包、Release 应用及临时叠加手写和图标的测试包均编译通过。核对 Release 内容和两个测试包中的新增回归，未运行 iPad 测试。以上检查不能说明真机交互效果或大文件性能。

## 真机走查

以下为完整走查清单。已执行范围和限制见[12 月 21 日真机记录](../../research/2026-12-21-ipad-library.md)。

只用 `-vr-fixture fresh -vr-library` 建立隔离样书。检查横竖屏、大字号、软键盘、长组名、中文与英文混合书名、空组、切组保留词、移动后筛选和同名标识。打开对话，整理另一书分组、取消再确认删组，核对对话、阅读位置和手写。用 `-vr-fixture resume` 检查重启后分组仍在，删除书籍再导入为新书。
