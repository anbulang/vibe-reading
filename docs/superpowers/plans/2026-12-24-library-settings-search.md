# 书库工具与设置 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让书库只有一个添加入口，搜索跟随书目，各场景共用一页设置。

**Architecture:** 保留 ReaderSession 和现有存储，书库只负责选择动作及展示状态。Foundation 层决定路由和自适应行为。SwiftUI 复用搜索控件和设置表单，配置与发送授权分开。

**Tech Stack:** Swift 6、SwiftUI、PDFKit、XCTest、SwiftPM、XcodeGen。

**Spec:** [书库工具与设置](../specs/2026-12-24-library-settings-search-design.md)

## Global Constraints

- 基于 `c6c1bea` 在现工作树的功能分支实施。只提交本次功能涉及的文件，保留已有交接、真机记录与本地配置。
- Mac 运行 `swift test --package-path ios --scratch-path ios/.build/library-tools-20261224/mac -j 4`。下文用「独立测试」指代此命令。测试文件位于 `ios/VibeReadingTests`，界面用例位于 `ios/VibeReadingUITests`，应用文件路径相对 `ios/VibeReading`。
- iPad 和模拟器保持空闲。仅编译界面用例。使用自制样本，禁用真实密钥和服务。

## Review Focus

- 批量只选一份时误入阅读，或取消后错误复用上次的选择模式。
- 窄屏、辅助字号、空库或读取失败时入口消失、重复或触控区域重叠。
- 搜索失焦、切换分组、多选和导入完成时关键词、可见结果或勾选错位。
- 从对话和首次确认打开设置后丢失原卡、草稿，或返回时仍显示旧接收方。
- 配置和授权互相混用，关闭重试、清除密钥和首次确认边界发生变化。

---

### Task 1: 合并添加入口

**Files:** `Books/LibraryImport.swift`、`Books/BookLibrary.swift`、`App/LibraryView.swift`、`App/ReaderSession.swift`、`Library/LibraryImportTests.swift`、`LibraryManagementSessionTests.swift`、`LibraryJourneyTests.swift`。

**Interfaces:** `LibraryPDFAction` 在选择文件前确定单选或多选，完成后生成打开文件或批量请求。共用 `library.addPDF` 菜单。

- [x] **Step 1: 添加失败用例。** 在独立测试中检查损坏副本提示能找到「添加 PDF → 打开一本」，覆盖单份、批量一份、多份与空结果。先运行独立测试加 `--filter LibraryImportTests`。Expected: 旧提示错误或无新动作类型。
- [x] **Step 2: 实现并验证。** 替换空态、错误和工具栏内入口，更新修复引导。调整界面用例验证菜单两项和选择模式。再运行上述命令。Expected: 路由、修复和去重测试通过。
- [x] **Step 3: 提交。** 运行独立测试及 `git diff --check`，通过后仅提交相关文件。

### Task 2: 搜索随书目自适应

**Files:** `Books/LibraryLayout.swift`、`App/LibraryView.swift`、`App/LibraryResults.swift`、`App/LibraryGroupEditor.swift`、`App/LibrarySearchField.swift`、`App/LibraryImportView.swift`、`Library/LibraryLayoutTests.swift`、`LibraryJourneyTests.swift`。

**Interfaces:** 搜索组件绑定原查询文本，按可用宽度和字号调整，保留 Task 1 的菜单与导入结果操作。

- [x] **Step 1: 先测布局和交互。** 新增宽屏、窄屏、辅助字号及残留关键词用例。运行独立测试加 `--filter LibraryLayoutTests`。Expected: 缺少搜索布局决策。
- [x] **Step 2: 实现搜索。** 将搜索框放入书目工具栏，窄屏展开、清空或收起，分组选书复用。调整界面用例覆盖切换、清空和导入后筛选。再跑相同命令。Expected: 布局边界均通过。
- [x] **Step 3: 提交。** 运行独立测试及 `git diff --check`，通过后仅提交相关文件。

### Task 3: 整页设置与模型管理

**Files:** `App/LibrarySidebar.swift`、`App/LibraryView.swift`、`App/ReaderScreen.swift`、`Cards/CardList.swift`、`Cards/ConversationPane.swift`、`App/ReaderSettingsView.swift`、`Cards/CloudConfirmationView.swift`（拆自 `Cards/CloudSettingsView.swift`）、`ios/Package.swift`、`Cards/CloudSettings.swift`、`Cards/CloudChat.swift`、`Cloud/CloudSettingsTests.swift`、`Cloud/CloudPresentationTests.swift`、`CardConversationTests.swift`、`LibraryJourneyTests.swift`、`ReaderJourneyTests.swift`。

**Interfaces:** 书库、阅读、对话和首次说明共用设置表单与同一会话的 CloudSettings。宽窄入口沿用 Task 2 的分栏判断。

- [x] **Step 1: 先测设置状态。** 覆盖无密钥、保存待授权、开启、更换、关闭失败重试和删除。运行独立测试加 `--filter CloudSettingsTests`。Expected: 缺少设置状态。
- [x] **Step 2: 接入设置。** 提供固定字段名、状态、权限及密钥操作。更新原卡、书库、首次确认与错误文案。补充界面用例并再次运行上述命令。Expected: 状态与实际发信资格一致。
- [x] **Step 3: 编译并提交。** 运行独立测试和 `xcodegen generate --spec ios/project.yml`，再运行 `xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath ios/.build/library-tools-20261224/dd CODE_SIGNING_ALLOWED=NO build-for-testing`。Expected: 全部测试通过，测试包编译成功。仅提交相关文件。

### Task 4: 文档与效果核验

**Files:** `README.md`、`docs/product/mvp-v0.3.md`、`PROJECT_STATUS.md`、本计划、对应设计和交付目录的独立 HTML 预览。

**Interfaces:** 使用前三项的最终控件、文案、布局阈值与隔离样书数据。预览只展示交互。

- [x] **Step 1: 同步文档。** 核对现行规格、说明、相对链接和旧文案。更新交接并单独保留其已有差异。
- [x] **Step 2: 检查效果。** 用本地浏览器检查样书搜索、菜单、设置和窄屏，保存图像。Expected: 无横向溢出，功能入口清晰，预览无网络读写。
- [x] **Step 3: 完成验证。** 重新运行独立测试和通用 iPad 编译，Release 命令使用 Task 3 命令并将 Debug 改为 Release、dd 改为 dd-release、build-for-testing 改为 build。检查 `git diff --check`。Expected: 测试与两次编译通过，交付时明确真机未测。仅提交本次文档。
