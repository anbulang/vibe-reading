# 书库与阅读器整合 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [x]`) syntax for tracking.

**Goal:** 把本机书库、手动分章和整页导航与 PR #8、#9 的阅读改进一起交付。

**Architecture:** 在 `codex/reader-next` 整合主分支 `185a98c`。窗口持有阅读器和会话，侧栏跟随卡片，正文由 PDFKit 定位，书库和读写队列都按书籍身份操作。

**Tech Stack:** iPadOS 18、Swift 6、SwiftUI、PDFKit、PencilKit、XCTest、XcodeGen。

**Spec:** [产品规格](../../product/mvp-v0.3.md)、[独立页面](../specs/2026-12-22-library-pages-design.md)、[阅读反馈](../specs/2026-12-21-reader-feedback-design.md)。

## Global Constraints

- 只用隔离样书和独立的「书库验证」。保留正常阅读版及其数据，不使用模拟器。Mac 只执行独立逻辑测试。
- 保留书籍、章节、笔迹和卡片的现有存储格式。删除必须核对范围，换书失败保留当前会话。
- 保留两个分支的测试和历史证据，整合后的实测结果单独记录。实笔验收与自动化分开。

## Review Focus

- 邻章高亮或圈选不改变正文页和撤销目标。
- 手动拆章后只向当前圈选页所在章的卡片复制，旧快捷目标须重新校验。
- 离开阅读页后仍能接收迟到的整页笔迹，相关书有未保存数据时阻止删除。
- 磁盘版本冲突不可被重试或批量删除绕过，其他书仍可管理。
- 重开混排 PDF 时按顶部锚点恢复倍率，卡片重排后保留手动滚动位置。

### Task 1: 整合阅读与书库

**Files:** `ios/VibeReading/App/ReaderScreen.swift`、`ReaderSession.swift`、`Cards/AttachmentPane.swift`、`Cards/CardList.swift`、`Reader/ReaderController.swift`、`Storage/ReaderStore.swift`、`ios/Package.swift`。

- [x] 对照 `ChapterSessionTests` 与 `AttachmentEditorTests` 的跨章用例，检查实际页、侧栏章和附件归属。补测手动拆章后的目标选择及失败重试。
- [x] 对照 `ReaderRestorationTests` 与 `LibraryManagementSessionTests` 的末笔、冲突和删除场景，补测非当前书的冲突与整批删除。
- [x] 保留 `ReaderControllerTests` 的两组缩放和交互测试，以及 `ReaderJourneyTests` 中标题、备注、键盘和整页导航断言。核对卡片列表旋转、聊天与草稿恢复。
- [x] 在 `README.md`、`PROJECT_STATUS.md` 和现行规格统一入口说明。检查 `git diff --cached --check` 和两边用例清单，提交整合结果。

### Task 2: 构建与复核

**Files:** `ios/project.yml`、`ios/VibeReadingTests`、`ios/VibeReadingUITests`、`PROJECT_STATUS.md`。

- [x] 从提交快照运行下列命令，核对两次逻辑回归零失败、测试包与应用构建成功，Release 无调试样书入口。
- [x] 按[设备隔离方法](../../research/2026-12-22-ipad-library-pages.md#复核方法)核对设备和用例。逐项比对实际执行结果，区分未运行、通过和失败。
- [x] 对照两条分支的差异、相对链接和工作区状态。按首轮独立审查意见补直接回归并修复。

```sh
swift test --package-path ios --disable-swift-testing
swift test --package-path ios --disable-swift-testing -c release
xcodegen generate --spec ios/project.yml
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Debug \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build-for-testing
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Release \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
git diff --check origin/main...HEAD
```

## 首轮审查与交付核对

- `0c66240` 提交快照通过 Mac 两组各 162 项逻辑测试、通用 iPad 应用和测试包构建、用例清单及发布包检查。首轮独立审查要求修正来源页越界和跨书删除拦截。
- `c68c978` 在 `ReaderStore.loadForOpening` 计算已校验记录的最大来源页索引。用三页 PDF、越界文本卡、越界笔迹副本和正常跨页附件验证，确认取消不会改变续读指针和旧记录。
- `6fa1643` 让 `ReaderSession.deleteBooks` 按所选书检查保存情况。覆盖校验失败、同版本重试、磁盘冲突和上一书末笔。关闭阅读器仍须等未结束的笔画。
- `9125762` 统一书名、组名、章名的可见性检查。两种构建配置各通过 168 项 Mac 回归。通用 iPad 测试包中 474 项用例已编译，设备锁屏，未执行。整合前历次真机成绩独立保留。
- 交付前在包含文档的最终提交上重新构建、核对两边的用例，复核独立审查结论、远端检查、分支及合并树。最终结果以 [PR #10](https://github.com/anbulang/vibe-reading/pull/10) 为准。
