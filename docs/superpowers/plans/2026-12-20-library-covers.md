# 书库封面与视图切换 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在本地书库看 PDF 首页封面，切换网格和列表后保留筛选与书籍操作。

**Architecture:** Core Graphics 按页渲染。BookLibrary 校验副本并持有可回收的内存缓存，独立执行渲染。SwiftUI 在同一份书单上切换布局，视图偏好单独保存。

**Tech Stack:** Swift 6、SwiftUI、Core Graphics、iPadOS 18、SwiftPM、XCTest、XcodeGen。

**Spec:** [书库封面与网格、列表切换](../specs/2026-12-20-library-covers-design.md)

## Global Constraints

- 不联网、不下载封面、不改原件和本地阅读数据。偏好独立于书单和笔记，隔离调试样书。
- Mac 只用自制 PDF 与临时目录运行独立测试。iPad 留给手写走查，不安装、不使用真机或模拟器。应用和测试包只做无签名通用编译。

## Review Focus

- 横版、旋转、非零裁剪框和超大页面显示完整首页，空白或损坏的文件不拖累其他书。
- 搜索和快速滚动时取消过期任务，同名、改名、删除与重导不会误用旧封面。
- 查看封面不更改书单、PDF、章节、进度、对话和手写，不跟随异常路径，不落盘缓存。
- 两种视图都能按当前书名和分组查找、续读与整理，切换保持条件、顺序和同名标识。
- 窄窗口、大字号、长标题和无可用副本仍可辨认书籍、操作菜单，测试样书与个人视图偏好隔离。

---

### Task 1 · 渲染 PDF 首页

**文件**　新增 `ios/VibeReading/Books/LibraryCover.swift` 和 `ios/VibeReadingTests/Library/LibraryCoverTests.swift`。

**接口**　`LibraryCoverRenderer.render(_:verifying:version:)` 在独立 actor 内渲染，调用时用 await。返回的 `LibraryCover` 区分首页图像、全白、副本无效和可重试。通过 `image` 取出按正确方向和比例绘制的可见首页。

- [x] 用自制 PDF 写 `testCoverUsesFirstPageAndPreservesAspectRatio`，首张红色、次张蓝色，检查色值及 384 × 512。另测横版、旋转、裁剪框、超大页面、空白和损坏。
- [x] 运行 `swift test --package-path ios --disable-swift-testing --filter LibraryCoverTests`，确认尚无封面渲染。
- [x] 用 Core Graphics 打开第 1 页，检查尺寸、权限及取消，按裁剪框和方向绘入最长边 512 像素的白底位图，空白或损坏时图像为 nil。
- [x] 复跑 Mac 全套，要求零失败。按路径提交本步实现、测试、设计、计划及交接。

### Task 2 · 接入本机书库和缓存

**文件**　修改 `ios/VibeReading/Books/BookLibrary.swift`、`ios/VibeReading/Books/LibraryCover.swift`、`ios/VibeReading/Books/LibraryShelf.swift`、`ios/VibeReading/Books/LibraryDeletion.swift`、`ios/VibeReadingTests/Library/LibraryCoverTests.swift`。

**接口**　`BookLibrary.cover(for book: ShelfBook) async -> LibraryCover` 使用第 1 步渲染器。书单不保存图片，删书与重导不复用已失效的封面。

- [x] 写 `testCoverIsReadOnlyAndSurvivesRename`，断言改名和调整分组复用图像，书单、原件、本机 PDF 和阅读存档未被加载操作改写。另测重名、缺副本、异常链接、删除、重导、取消、渲染时副本变化。
- [x] 跑 `swift test --package-path ios --disable-swift-testing --filter LibraryCoverTests`，确认缺少书库封面接口。
- [x] 沿用 `localSource(for:)` 校验路径，按内容身份与文件版本复用，限制缓存成本 24 MiB。渲染返回后复核，丢弃过期结果，提交删除后清理目标缓存。
- [x] 复跑 Mac 全套，要求零失败，更新交接并按路径提交。

### Task 3 · 切换视图、接入封面与回归

**文件**　修改 `ios/VibeReading/App/LibraryView.swift` 和 `ios/VibeReadingUITests/LibraryJourneyTests.swift`，新增 `ios/VibeReading/App/LibraryResults.swift`、`ios/VibeReading/App/LibraryBookCover.swift`、`ios/VibeReading/Books/LibraryLayout.swift` 和 `ios/VibeReadingTests/Library/LibraryLayoutTests.swift`。同步 README、现行产品规格和交接。

**接口**　`LibraryView(session:)` 继续管理搜索和分组，`LibraryLayout` 表示网格或列表。结果区域共用同一份书目、`BookLibrary.cover(for:)`、页码和菜单。

- [x] 写布局与独立偏好测试，运行 `swift test --package-path ios --disable-swift-testing --filter LibraryLayoutTests` 确认缺少布局支持。先补切换保留搜索与分组、重开偏好、两种布局续读和菜单、缺副本的界面测试，只编译。
- [x] 接入可直接切换的网格和列表、带书名的占位封面、按宽度和字号调整的懒加载书目。默认网格，偏好不改书单。保留同名标识、进度、分组和操作，处理取消。
- [x] 同步文档，执行验证命令、发布包检查、临时合并编译和链接检查，更新交接并提交。
- [x] 独立审查本轮全部改动，按影响处理问题并回归。
- [x] 2026-12-21 在获准使用的 iPad 上用隔离样书验证封面比例、缺副本、网格和列表切换、筛选和重启偏好。
- [ ] 仍需核对大量封面快速滚动、窄窗口与旁白。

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

核对两组 Mac 测试零失败、测试包和 Release 分别出现 `TEST BUILD SUCCEEDED`、`BUILD SUCCEEDED`。发布包仅 iPad，无样书、测试包和签名材料。临时副本叠加原工作树的手写与图标编译，核对测试包内容和文档链接。

## 审查与回归记录

2026-12-20，独立审查覆盖 `d87c50e..2500f08`。在[封面测试](../../../ios/VibeReadingTests/Library/LibraryCoverTests.swift)和[布局测试](../../../ios/VibeReadingTests/Library/LibraryLayoutTests.swift)补回归。

- 替换副本后旧书仍显示第 2 页。封面和进度分开读取，展示时统一判断。确认身份不符后显示「副本不可用」并更新旁白提示。全白首页保留页码，重导原件后恢复。正在读的书仍能返回阅读现场。
- 旧书首页全白或身份不符时，同一版本连续查看三次原先要核验三次。现在缓存这两种稳定结果，文件变化时重新检查。取消和临时读取失败留给下次重试。
- 用合成文件在排队期间短暂换成链接，再恢复原路径，复现了错误封面。改为从书库根目录拒绝链接，校验和按需绘制共用已核对的只读文件句柄。
- 菜单和页码统一预留 44 点，图标随字号放大到 40 点为止。Mac 验证尺寸计算，实际触控、大字号显示和旁白仍待真机走查。

Mac 独立测试书库 81 项、分章 19 项通过。临时 Release 副本另测 96 本同名书的 384 次请求与取消、16 种裁剪尺寸和旋转组合、256 次重复绘制后的文件句柄数量。用 AddressSanitizer 运行 20 项封面和 3 项压力测试全部通过。无签名通用 iPad Debug 测试包、Release 及叠加手写与图标的临时测试包都编译通过。iPad 专用封面显示测试和 16 条书库界面测试未运行。

## 真机走查

以下为完整走查清单。已执行范围和限制见[12 月 21 日真机记录](../../research/2026-12-21-ipad-library.md)。

1. 运行 iPad 测试包中的 `testGridAndListShowBothEndsOfALandscapeCoverAtOriginalAspect` 和 `LibraryJourneyTests`。确认横版首页在大、小封面里都能看到两侧且上下留白。
2. 用 `-vr-fixture fresh -vr-library` 进入隔离书库，核对默认网格、页码、长标题和同名短标识。另用 `-vr-fixture fresh -vr-library -vr-missing-copy` 检查占位封面和「副本不可用」。
3. 在隔离书库导入多份自制 PDF。横竖屏和窄窗口下快速滚动，放大到最大辅助字号，检查菜单不遮挡页码。用旁白找到书籍和独立菜单。测试搜索、切组、切换视图、取消删除及续读。
4. 用 `-vr-fixture resume` 确认偏好保留且不影响个人书库。核对阅读位置、对话和笔迹。
