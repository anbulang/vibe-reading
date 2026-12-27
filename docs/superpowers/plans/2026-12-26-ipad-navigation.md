# iPad 阅读与书库导航实施计划

> 按 superpowers:executing-plans 在本地独立工作区执行。

目标为精简书库操作，恢复表单窗口，支持页码跳转。沿用 Swift 6、iPadOS 18、SwiftUI、PDFKit 和既有存储。见[设计](../specs/2026-12-26-ipad-navigation-design.md)。

## Global Constraints

仅隔离样书、真机或通用 iOS 编译。不得用模拟器或真实模型服务。保留上一轮修复。

## Review Focus

- 首尾页与越界输入、键盘回车和取消。
- 横屏键盘与分章编辑、设置密钥行。
- 管理窗口关闭时搜索、当前书和对话草稿。
- 分组二级表单、批量保存后的返回位置。
- 窄屏、辅助字号及选择状态下的可用操作。

### Task 1: PDF 跳页

- [x] 在 ios/VibeReadingTests/Chapters 和 ios/VibeReadingUITests/ChapterManagementTests.swift 写边界与跳页、取消测试。先验证旧版没有有效跳转。
- [x] 在 ios/VibeReading/Books 与 App/ReaderScreen.swift 共用页码解析，按钮弹窗调用 ReaderController.go(toPage:)。
- [x] 执行 `swift test --package-path ios`，复核页码边界和章节表单。
- [x] 在隔离真机核对跳页后的原文和跨章结果。

### Task 2: 表单窗口与目录

- [x] 在 ios/VibeReadingUITests/PageAssertions.swift 增加表单几何断言，更新章节、书库、授权测试，确认旧版全屏与目标不符。
- [x] 在 ios/VibeReading/App/ReaderScreen.swift、LibraryView.swift 与 Cards/CloudConfirmationView.swift 统一使用表单窗口。去掉目录导入与设置。保护在编内容和保存中的操作。
- [x] 验证子页返回、分组更新、回到授权及取消。

### Task 3: 书库和交付

- [x] 在 ios/VibeReadingUITests/LibraryJourneyTests.swift 覆盖工具顺序、隐藏续读、点书恢复与窄屏布局。
- [x] 改 ios/VibeReading/App/LibraryView.swift 和 LibrarySearchField.swift，保留导入菜单、搜索和选择。
- [x] 更新 docs/product/mvp-v0.3.md 与 PROJECT_STATUS.md。运行 Debug 和 Release 的 Swift 测试、xcodegen generate、通用 iOS build-for-testing 与 Release build、git diff --check。真机结果单独记录。

## 验收记录

- Mac 运行 `swift test --package-path ios -j 4` 和 `swift test --package-path ios -j 4 -c release`，各通过 281 项。
- 在 ios 目录运行 `xcodegen generate`，使用通用 iOS 目标编译，无设备操作。Debug 的 `build-for-testing`、Release 的 `build` 均成功。可用以下命令复核。

```sh
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Debug -destination generic/platform=iOS CODE_SIGNING_ALLOWED=NO build-for-testing
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading -configuration Release -destination generic/platform=iOS CODE_SIGNING_ALLOWED=NO build
```

### 真机验收

以下为基于 `debcb3e` 的导航版本，早于与 PR #22 的整合。

- [x] 用独立应用标识和自制书，跑 ChapterManagementTests。验收目录没有旧入口、管理窗口可见背景、预览和撤销、非法输入时不可跳转、取消不翻页、键盘回车跳到最后页和重启续读。
- [x] 跑 LibraryJourneyTests 的网格、竖屏、分组、多选、设置和续读场景。iPad 竖屏和辅助字号下复核书库操作，返回仍保留关键词。
- [x] 跑 ReaderJourneyTests 的配置、授权、草稿和快速滚动场景。只用隔离配置，验证保存后回到确认界面，按确定前不发送。

2026-12-26 22:20（北京时间）在 iPad Air 11 英寸 M3、iPadOS 27.2 上完成。先为独立的书库验证应用构建签名 Debug 测试包，使用 `xcodebuild test-without-building` 与 `-only-testing` 串行跑各批次。用 `xcrun xcresulttool get test-results tests` 对照方法清单与真机标识。

| 批次 | 通过 | 失败 | 跳过 |
| --- | ---: | ---: | ---: |
| 首批跳页、窗口与导入 | 11 | 1 | 0 |
| 章节、书库和阅读回归 | 18 | 1 | 0 |
| 设置修正后复测 | 6 | 0 | 0 |
| 章节恢复与分组操作 | 9 | 0 | 0 |

横屏表单的尺寸类别可能是 compact，导致输入行堆叠，占用键盘上方空间。按表单实际宽度和辅助字号判断换行，给 `testCloudConfigurationReturnsToConsentAndReferenceReturnsToSameCard` 添加键盘上方可点击断言。该用例和 `testEmptyLibraryCanRevokeCloudAccessAndDeleteTheSavedKey` 在复测中都通过，覆盖两个初始失败。Xcode 共记录 12 次等待动画完成通知超时，随后继续执行。未单独测量用户操作延迟。

按用例标识去重，40 项末次结果全通过。9 项单元和集成，31 项界面（章节 8、书库 17、阅读 6）。未跑全部 631 项，极窄分屏和个人数据内容未验证。已核对签名、权限和代码一致性，通过后原位安装 Release，卸载隔离应用和测试助手。用 `xcrun devicectl device info apps` 和 `info files` 确认最后仅余一个正常版，升级前后书库和文稿的文件路径、大小及修改时间一致。

### 整合章末整理后的复核

- 基线为 `a0438c5`。保留阅读页与书库的「输出」入口、目录中的本章材料操作和两项独立授权。4 处从阅读目录打开设置的测试步骤改用书库设置窗口。需要返回阅读时直接点正在读的书。
- 两个配置的 Mac Swift 测试各通过 437 项。通用 iOS 目标的 Debug 测试包与 Release 应用均编译成功，编入 715 个单元和集成测试、88 个界面测试。没有在 iPad 执行这 803 项。
- 后续真机核对页码和「输出」并排时的触控范围、授权变化后返回原书、章末提示与草稿保留，另验分屏和系统文件选择器。
