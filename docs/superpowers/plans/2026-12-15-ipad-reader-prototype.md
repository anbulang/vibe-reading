# 第一阶段 iPad 阅读原型 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 让读者在 iPad 上跨次读完真实 PDF 的一整章，用 Apple Pencil 第二代一次落笔选文并标记或展开同卡模拟解释。支持双击切工具、压感与倾斜书写、提取和重开找回。

**Architecture:** 应用持有一份只读 PDF，SwiftUI 管理页面外的状态，UIKit 让 PDFView 与逐页 PKCanvasView 保持稳定。文字来源按本地文件内容与绝对页内范围识别，原笔迹按页保存，手动收录后复制到卡片。先跑通真机书写与重开，再接入卡片、模拟对话和提取。

**Tech Stack:** iPadOS 18.0+、Swift 6、SwiftUI、UIKit、PDFKit、PencilKit、CryptoKit、Foundation、XCTest、XCUITest、XcodeGen 2.44.1。

**Spec:** [第一阶段技术选型与设计](../specs/2026-12-15-ipad-reader-prototype-design.md) · [交互基线](../../product/mvp-v0.3.md) · [原型预览](../../design/2026-12-15/ipad-reader-p1/README.md) · [真机走查单](2026-12-15-ipad-reader-field-check.md)

2026-12-19 补充　原任务 4–5 的选段与回看交互以[标记与卡片双向定位](2026-12-19-mark-card-sync.md)为准。点两侧均能找回同一出处，长按高亮可直接删除整卡。

## Global Constraints

- 仅 iPad，iPadOS 18.0 起，Swift 6 语言模式。应用无第三方运行时依赖。系统下限只针对原型。
- 一次阅读一份本地文字 PDF。第 2 章的真实验收范围是 PDF 第 25–63 页，即 `24..<63`。不按书名或页数硬编码，目录决定范围。整章可跨次继续。
- 顶部只有「选文」「书写」两种笔模式。选文后松手即标黄并存卡，点「标记 🟡」可换色或取消。点按或滑到「解释」抬笔，在同卡打开对话。拿到有效解释后，默认标记显示极光紫。新书默认选文。书写、套索或取消都不自动建卡。
- 第二代为原生支持目标。PencilKit 接手书写，UIKit 接收笔身双击与选文触点。双击遵循系统偏好。无压感可停笔滑选，普通点按始终可用。不依赖悬停或 Pencil Pro 专有动作。
- 一笔归起笔页，一次选文限一页。坐标只绑定原始 PDF 页与原版面。黑、蓝、红、绿四种笔色，整笔橡皮、撤销、重做和套索。
- 卡片使用稳定 UUID，聊天仅在原卡展开。模拟回答标「模拟解释」。全程离线可用，不接真实 AI，不上传内容，不改源文件。预览中的例文不得替换实际书页。
- 实际样本只从设备「文件」打开，测试自动生成自有内容。日志和版本库禁存用户资料。无章末输出栏，不做脑图、录制、EPUB/网页引擎或 OCR。
- 验收建议为自动坐标误差 ≤ 0.5 PDF pt，真机 10 轮同倍率漂移 ≤ 2 PDF pt，无丢笔、串页、误建卡。新手独立完成目标为 3 人中至少 2 人。未测项单列。

## Review Focus

1. 同页重复词、代码标识符被拆成多段。卡片按位置区分，异常摘录能回原处。任务 4。
2. 画笔抬起后最后一次变更晚于滚出、旋转或切书。必须回写起笔页，旧回调不覆盖新版本。任务 2、3。
3. 选区和覆盖层的坐标在非零裁切、页面旋转或折叠侧栏后仍可逆。任务 2、4。
4. 生成中切卡、离线失败、重试或关闭面板时，回复与草稿不串卡。任务 5。
5. 一组笔迹被两张卡收录后擦掉原迹，单卡更新失败时，旧附件、第二张卡与会话仍保留。任务 6。
6. 笔压估值迟到、一次双击被多页处理、滑选菜单抢走正在拖动的选区。验证空闲时才切换、一次手势最多一次提交、书写绝不发起解释。任务 2、4、5。

---

## 执行顺序与工程边界

[iPad 工程](../../../ios/project.yml)已建立。实际提交、命令和验证结论见[项目状态](../../../PROJECT_STATUS.md)。勾选表示该步骤已执行。涉及真机或实笔的复合步骤保留未勾选状态，自动测试结果单独记录。

每项先加入可编译但尚不满足断言的最小接口和测试，确认行为失败，再补最小实现。只看到缺文件、签名失败或无法连接真机时，先修环境，不能算红灯。每项只提交该项文件，执行前核对已有改动。

任务末尾的提交说明用于划分改动范围。仅在相应分支及提交动作已获授权时执行。未获授权时记录文件、差异和测试结果，不修改默认分支历史，不推送。

| 可试用版本 | 做到哪一步 | 观察什么 |
|---|---|---|
| 能读、能写、能接着读 | 任务 1–3 | 优先把这一版装到 iPad。交替滚动和书写，次日能否找回第 49 页最后一笔 |
| 能标记和看解释 | 任务 4–5 | 先标记再解释只出现一张卡，收起继续读，不被迫交流 |
| 完整阅读原型 | 任务 6–7 | 主动提取、修改、恢复和第一轮新手试用。记录对接下一阶段的阻塞项 |

| 路径 | 责任 | 首次出现 |
|---|---|---|
| `ios/project.yml`、`ios/.gitignore` | XcodeGen 工程、共享 scheme 以及忽略派生文件 | 1 |
| `ios/VibeReading/App/` | 应用入口、文件导入、工具栏、可恢复的阅读会话、侧栏容器 | 1 |
| `ios/VibeReading/Books/` | 文件字节身份、只读副本、书签与章节范围 | 1 |
| `ios/VibeReading/Reader/` | 唯一 PDFView、位置、页几何、覆盖层与文字选区 | 1、2、4 |
| `ios/VibeReading/Ink/` | 笔模式、双击偏好、独立画布、套索、笔迹附件 | 2、6 |
| `ios/VibeReading/Storage/` | 版本化原子文件、失败恢复和修订顺序 | 3 |
| `ios/VibeReading/Cards/` | 统一集合、原文定位、模拟对话及手写更新 | 4–6 |
| `ios/Fixtures/` | 合成 PDF 工厂，仅测试 target 和 Debug 演示入口使用 | 1 |
| `ios/VibeReadingTests/`、`ios/VibeReadingUITests/` | 单元与集成断言、稳定可见流程 | 1、7 |

### 开发和验证命令

以下命令从仓库根目录在同一 zsh 会话执行。每次新增文件重新生成工程。按[本地运行说明](../../../README.md#本地运行)配置签名和环境变量 `VR_IPAD_UDID`。仅使用指定的 iPad 真机，不启用模拟器。个人团队和设备标识均保留在本机。

```sh
xcodebuild -version
xcodegen --version
export VR_DERIVED="$PWD/ios/.build/DerivedData"
run_vibe_reader_tests() {
  [[ -n "$VR_IPAD_UDID" ]] || { echo '请先指定真机 UDID' >&2; return 1; }
  xcodegen generate --spec ios/project.yml || return 1
  xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading \
    -destination "platform=iOS,id=$VR_IPAD_UDID" -derivedDataPath "$VR_DERIVED" \
    -jobs 2 -parallel-testing-enabled NO -collect-test-diagnostics never test "$@"
}
```

`run_vibe_reader_tests -only-testing:VibeReadingTests/ChapterIndexTests` 运行一个类，多个类可重复传 `-only-testing:`。通过标准是所列测试实际执行、0 failures、`** TEST SUCCEEDED **`。在任务 7 之前只把已有 target 加入 test action。每个任务的文件名均从仓库根目录起算，大括号内是同目录的文件名。

### Task 1 · 从「文件」打开一本书并读到下一章

**Files**
- 创建 `ios/project.yml`、`ios/.gitignore`、`ios/VibeReading/App/{VibeReadingApp,ReaderScreen,ReaderSession}.swift`、`ios/VibeReading/Books/{BookLibrary,ChapterIndex}.swift`、`ios/VibeReading/Reader/{PDFReader,ReaderController}.swift`。
- 创建 `ios/Fixtures/SamplePDF.swift` 和 `ios/VibeReadingTests/{BookLibraryTests,ChapterIndexTests}.swift`。

**Interfaces**
- 输入为系统选择器返回的文件 URL。输出由 `actor BookLibrary` 提供 `importPDF(from: URL) async throws -> Book`、`current() async throws -> Book?`。Book 含 `id: String` 和只读 `url: URL`。
- `ChapterIndex.make(pageCount: Int, entries: [OutlineEntry]) -> [Chapter]` 接收标题和零基起页，Chapter 含 `title: String`、`pages: Range<Int>`。无目录返回覆盖全书的「未识别章节」。
- `@MainActor ReaderSession` 持有书、章节、当前页和侧栏开合。SwiftUI 的 PDFReader 桥接 `ReaderController.open(_ book: Book)` 与 `go(toPage index: Int)`，相同 ID 不重建文档。

- [x] **1.1 建立最小测试宿主。** XcodeGen 项目名和共享 scheme 均为 VibeReading。创建应用与同名模块、宿主单测 VibeReadingTests。设置 `TARGETED_DEVICE_FAMILY=2`、`SWIFT_VERSION=6.0`、`IPHONEOS_DEPLOYMENT_TARGET=18.0`、自动生成 Info.plist、iPad 横竖屏，bundle ID 暂用 `com.anbulang.vibereading.prototype`。忽略生成的 .xcodeproj、DerivedData、xcresult 与真实样本。运行 `xcodegen generate --spec ios/project.yml && xcodebuild -list -project ios/VibeReading.xcodeproj`，目标和 scheme 均应出现。
- [x] **1.2 写失败测试。** SamplePDF 用 UIGraphicsPDFRenderer 生成可选英文、同页两处 stride、图形和校准十字，PDFKit 添加书签。合成数据写入测试临时目录。目录边界直接用数值夹具，避免生成数百页。

```swift
func testChapterEndExcludesNextChapter() {
    let chapters = ChapterIndex.make(pageCount: 281, entries: [
        .init(title: "2_Working_with_Text_Data", start: 24),
        .init(title: "duplicate", start: 24), .init(title: "3_Attention", start: 63),
        .init(title: "bad", start: 281)
    ])
    XCTAssertEqual(chapters.map(\.pages), [0..<24, 24..<63, 63..<281])
}
```

- [x] **1.3 补导入测试。** `testNoOutlineStillReadsAllPages` 断言无目录时可读 3 页。用两个同内容异名文件和一个同名异内容文件做 `testIdentityFollowsBytes`，断言前者 ID 相等、后者不等。用 `testRejectedFileKeepsCurrent` 断言坏文件、受限和取消都不替换当前书，成功导入后源文件摘要不变。
- [x] **1.4 跑红灯。** `run_vibe_reader_tests -only-testing:VibeReadingTests/ChapterIndexTests -only-testing:VibeReadingTests/BookLibraryTests`。预期章节边界、当前书或文件身份断言失败。
- [x] **1.5 实现导入与章节。** 用 fileImporter 限定一种 PDF、单选。获取安全作用域，使用 NSFileCoordinator 协调拷贝，先校验临时副本，分块计算摘要，成功才发布书籍目录与 current.json。I/O 不阻塞主线程，解析用独立的短生命周期 PDFDocument，不把 PDFKit 对象跨 actor 传递。目录提取和回退按设计执行。
- [x] **1.6 实现可阅读页面。** 首次只有「打开 PDF」。重开本地书，标题菜单可换书和跳章。用单页连续纵向 PDFView、cropBox、默认适宽。观察可见页变化更新当前章，更新界面时不要重复执行跳页。新书默认收起侧栏。≥ 960 pt 时可展开 35% 侧栏，宽度限制在 320–420 pt，更窄时浮层展示。空书或导入失败保留原操作入口。
- [x] **1.7 复跑 1.4 至通过。** 模拟器打开自制页，目录跳章、越过边界、取消导入后仍能继续阅读。检查模拟器没有缺失动态库或空白页。
- [x] **1.8 提交。** 只暂存 1.1–1.6 的文件，核对 `git diff --cached --stat`，提交 `feat(reader): 打开本地 PDF 并按目录连续阅读`。

### Task 2 · 在原书页上写字，先解决手势与坐标

**Files**
- 创建 `ios/VibeReading/Reader/{PageGeometry,PageOverlayProvider}.swift`、`ios/VibeReading/Ink/{InkCanvas,InkPalette,InkSession,PencilInteractionController,PencilToolPolicy}.swift`。
- 修改 `ios/VibeReading/App/{ReaderScreen,ReaderSession}.swift`、`ios/VibeReading/Reader/ReaderController.swift`、`ios/Fixtures/SamplePDF.swift`。
- 测试 `ios/VibeReadingTests/{PageGeometryTests,InkSessionTests,PencilToolPolicyTests}.swift`。

**Interfaces**
- 使用 Book.id、PDFView 页转换。新增 `PageKey(bookID: String, index: Int)`、`PenMode.select/write`、`PageGeometry(canvasToPage: CGAffineTransform, crop: CGRect, rotation: Int)` 和 `map(to: PageGeometry) throws -> CGAffineTransform`。
- `InkSession` 按 PageKey 保留 `InkPage(revision: UInt64, geometry: PageGeometry, drawingData: Data)`。一页一个当前画布令牌。提供 `attach(_ key: PageKey) -> UUID`、`accept(_ page: InkPage, for key: PageKey, token: UUID) -> Bool`。卸载不删除内存快照，下一任务连接落盘。
- `@MainActor PencilInteractionController` 只绑定一次阅读宿主。由 `PencilToolPolicy.resolve(_ action: UIPencilPreferredAction, state: ToolState) -> ToolEffect` 决定是否切换、显示面板或保持原状。状态含当前与上一工具、最近笔色、交互是否空闲。选文纳入工具历史，临时弹层不纳入。

- [x] **2.1 写失败测试。** 用非零 crop、0/90/180/270°、横竖布局和 1/2/3 倍缩放。校验已知角点对应位置和三个不对称内点往返。另写 `testRejectsSingularMap`、`testInkBelongsToStartingPage`、`testRecycledViewCannotWriteAnotherPage`。断言奇异变换拒绝编辑，越界不产生下一页记录，已失效令牌提交被拒。

```swift
let source = PageGeometry(canvasToPage: .init(a: 1, b: 0, c: 0, d: -1, tx: 12, ty: 820),
                          crop: CGRect(x: 12, y: 28, width: 612, height: 792), rotation: 0)
let target = PageGeometry(canvasToPage: .init(a: 0, b: 1, c: 1, d: 0, tx: 12, ty: 28),
                          crop: source.crop, rotation: 90)
let p = CGPoint(x: 72, y: 98)
let q = p.applying(try source.map(to: target))
XCTAssertEqual(q.x, 694, accuracy: 0.5)
XCTAssertEqual(q.y, 72, accuracy: 0.5)
let restored = q.applying(try target.map(to: source))
XCTAssertLessThanOrEqual(hypot(restored.x - p.x, restored.y - p.y), 0.5)
```

- [x] **2.2 补双击策略测试。** `testEraserRoundTripRestoresBluePencil` 从蓝色铅笔切整笔橡皮再回蓝笔。`testPreviousReturnsToSelection` 验证选文与书写互切，无历史不猜。`testBusyOrDisabledDoesNothing` 覆盖正在写、选文待确认、套索、编辑输入框、失焦、关闭与系统快捷指令。`testPaletteOnlyTogglesOnePanel` 验证相应偏好仅打开或收起一个面板。
- [x] **2.3 跑红灯。** `run_vibe_reader_tests -only-testing:VibeReadingTests/PageGeometryTests -only-testing:VibeReadingTests/InkSessionTests -only-testing:VibeReadingTests/PencilToolPolicyTests` 应在换向、越界、旧令牌或双击策略断言失败。
- [x] **2.4 实现逐页覆盖。** ReaderController 强持有 provider 并在设置 PDF 文件前注册。每页提供透明容器和画布，布局稳定后由三个不共线的局部点经 PDFView 转成页坐标构建映射。合成原映射与新映射的逆，已有画布仅因视图缩放时不重复改写原绘图。失配时只读提示。释放离屏视图，保留未提交变更。
- [x] **2.5 实现两模式与笔触。** 选文时关闭覆盖层命中。书写时仅收 Pencil，禁画布自滚动，保留 PDFView 滚动缩放。用原生 PKInkingTool 的铅笔和普通笔呈现，压感、倾角和方向交给 PencilKit，不手绘等宽折线。可移开的工具条有四色、整笔橡皮、当前页撤销和重做。越界由起笔页裁切并提示，空白间隙不创建页。后续任务接入选文动作与套索。
- [x] **2.6 连接笔身操作。** 在 ReaderController 挂一个 UIPencilInteraction，卸载时解除。每次 `pencilInteraction(_:didReceiveTap:)` 读取 `preferredTapAction` 并按技术设计的偏好表更新唯一工具状态。关闭、未知和系统快捷指令无 App 动作。原落点预览按[实笔修订](2026-12-20-writing-gestures.md)单独移除，保留双击交互。
- [ ] **2.7 复跑 2.3 至通过。** 用合成页加载已知 PKDrawing，观察双指缩放和旋转后参照点。真机可用时先做走查 A2–A4 与 C1–C3 已接入部分，记录一次双击的实际切换数。重开留给任务 3。
  - 2026-12-20 [#2 实笔专项挂起](https://github.com/anbulang/vibe-reading/issues/2)。[实书 A2、A4](../../../PROJECT_STATUS.md#2026-12-20-实书跨页与缩放对齐)及 [A3 十轮量测](../../research/2026-12-20-ipad-ink-drift.md)通过。待 Apple Pencil Pro 就绪后从 [C1–C3](2026-12-15-ipad-reader-field-check.md#c-组--apple-pencil-少点几次能否仍选得准)继续。第二代另待相应实笔和兼容 iPad，分笔型记录。
- [x] **2.8 提交。** `feat(ink): 支持原页压感倾斜书写和按系统偏好双击换工具`。

### Task 3 · 确保最后一笔、阅读位置和模式可恢复

**Files**
- 创建 `ios/VibeReading/Storage/{ReaderStore,ReaderRecord,AtomicFiles}.swift`、`ios/VibeReading/Reader/ReadingPosition.swift`。
- 修改 `ios/VibeReading/App/{ReaderSession,ReaderScreen}.swift`、`ios/VibeReading/Ink/{InkSession,InkCanvas}.swift`、`ios/VibeReading/Reader/{PageOverlayProvider,ReaderController}.swift`。
- 测试 `ios/VibeReadingTests/{ReaderStoreTests,ReaderRestorationTests}.swift`。

**Interfaces**
- 输入 PageKey、InkPage 与 `ReaderRecord`。后者保存版本、修订号、`ReadingPosition(pageIndex: Int, pagePoint: CGPoint, fitRatio: CGFloat)`、模式、笔种和颜色，后续任务以兼容默认值增补 cards 和面板状态。
- `actor ReaderStore` 提供 `loadInk(_ key: PageKey) throws -> InkPage?`、`saveInk(_ page: InkPage, for key: PageKey) throws -> Bool`、`loadRecord(_ bookID: String) throws -> ReaderRecord?`、`saveRecord(_ record: ReaderRecord, for bookID: String) throws -> Bool`。跨 actor 调用用 await。未找到返回 nil，拒绝旧版本返回 false，损坏或 I/O 失败抛错。注入文件写入函数模拟磁盘错误。

- [x] **3.1 写失败测试。** 下段为 `testOldWriteCannotWin`，两份 InkPage 由测试工厂为同页生成，修订号分别为 4 和 3。用全新实例回读，避免只检查内存。

```swift
let accepted = try await store.saveInk(newer, for: key)
let stale = try await store.saveInk(older, for: key)
let disk = try await reopened.loadInk(key)
XCTAssertTrue(accepted)
XCTAssertFalse(stale)
XCTAssertEqual(disk?.revision, 4)
XCTAssertEqual(disk?.drawingData, newer.drawingData)
```

- [x] **3.2 加入故障与恢复测试。** `testEndBeforeDrawingChange` 顺序触发抬笔、离屏、延迟变更、重新挂载，断言末笔存在且只写原页。`testEmptyDrawingAfterErase` 断言擦除后重开为零笔。`testFailedWriteAndRetry` 注入首次失败，旧文件可读、内存仍脏，重试后恢复新值。`testDamagedDataNeverOverwritten` 断言坏数据和未知版本不被空状态替换。`testRestoreAtDifferentWidth` 断言页号相同、页内参照点未改变、比例受限且侧栏开合不重载 PDF。
- [x] **3.3 验证笔触再跑红灯。** 在 ReaderRestorationTests 加入 `testPencilAttributesSurviveLateUpdate`，构造四个不同压力、倾角、方向的 PKStrokePoint，其中一个方位角取 3.72 rad。先写估计版，再投递抬笔后的最终版，重开核对控制点个数、墨水、颜色、压力、倾角和方向。方向按整圈差值比较，见技术设计。运行 `run_vibe_reader_tests -only-testing:VibeReadingTests/ReaderStoreTests -only-testing:VibeReadingTests/ReaderRestorationTests`，预期新实例恢复或迟到写入断言失败。
- [x] **3.4 实现文件层。** 读写技术设计中四种文件。按书、页和文件种类独立编号，首次读盘初始化修订号。同一 actor 内完成校验与原子替换，中间无可重入的 await。写入失败的最新修订保留待重试，旧任务不能覆盖。非空存档解码失败显示只读错误。
- [x] **3.5 连接绘图和生命周期。** 变更回调立即抓取 PKDrawing 快照，序列化和 I/O 在主线程外排队。抬笔时不能直接丢掉委托。若同一页在末笔回调到达前重新显示，复用该页未结束的画布和令牌，不能先挂载空画布。完全卸载后才换代。离屏、换书、后台刷新，写入确认后才标记已保存。加载完成回调核对书、页、令牌和修订号。程序恢复不生成新编辑。仅保留可见页、待写入页及当前工具需要的画布。
- [x] **3.6 保存和恢复视口。** 在页变更、缩放及滚动稳定后按页上缘采样。用公开的可见页或滚动结束监测补足同一页内的位移，300 ms 合并写入，后台立即刷新。记录相对适宽倍率并在新视口恢复位置。模式或侧栏切换等当前笔画完成。失败显示「未保存，重试」并保留当前书。
- [ ] **3.7 复跑 3.3 与前序测试。** `run_vibe_reader_tests -only-testing:VibeReadingTests` 应全绿。在真机执行[走查 A1–A5 和 C1–C3 已接入部分](2026-12-15-ipad-reader-field-check.md)。发现错位、串页、丢笔先补回归和修正。设备不可用时可继续静态检查，真机项目记录为未验证。
- [x] **3.8 提交。** `feat(storage): 恢复原始墨迹与阅读位置并防止过期写入`。

### Task 4 · 选文后才出现动作，同一位置只留一张卡

**Files**
- 创建 `ios/VibeReading/Reader/{TextAnchor,SelectionController,HighlightLayer,PencilChoiceState,PencilSelectionGesture,SelectionMenu}.swift`、`ios/VibeReading/Cards/{ChapterCards,CardList}.swift`。
- 修改 `ios/VibeReading/Reader/{ReaderController,PageOverlayProvider}.swift`、`ios/VibeReading/App/{ReaderSession,ReaderScreen}.swift`、`ios/VibeReading/Ink/PencilInteractionController.swift`、`ios/VibeReading/Storage/ReaderRecord.swift`。
- 测试 `ios/VibeReadingTests/{SelectionControllerTests,ChapterCardsTests,PencilChoiceStateTests}.swift`。

**Interfaces**
- `TextAnchor` 保存 PageKey、按原顺序排列的 `[NSRange]`、逐行 PDF 矩形、原始引文与需核对标志。身份 `TextKey` 只由 PageKey 和非空范围组成。来源 `CardSource.text(TextAnchor)`，任务 6 增加手写来源。
- `ChapterCards.upsert(_ anchor: TextAnchor, action: CardAction) -> UUID` 为 mutating，动作 `.mark(HighlightColor)` 或 `.explain`。卡片含 id、来源、可选高亮色。列表 `items` 只含卡片。暂选只存于 SelectionController。
- `SelectionController.anchor(from: PDFSelection, in: PDFDocument, bookID: String) -> TextAnchor?`。输入只允许同一页；没有有效几何或范围返回 nil。
- `PencilChoiceState.reduce(_ event: ChoiceEvent) -> ChoiceEffect` 接收手势 ID、单调时间、临时锚点、位置、可选的可靠压力及菜单矩形。状态依次为选文、展示菜单、预选、结束或取消。输出计时、更新预选、恢复拖选、保留选区或提交一次。用可手动推进的时钟测试，不让测试线程实际等待。

- [x] **4.1 写失败测试。** 在同一页生成两个同文不同范围的 anchor。加入 `testExplainBeforeMark` 与 `testOverlapStaysDistinct`，检查两种操作顺序和交叠范围。

```swift
var cards = ChapterCards()
let id = cards.upsert(first, action: .mark(.yellow))
XCTAssertEqual(cards.upsert(first, action: .explain), id)
XCTAssertNotEqual(cards.upsert(second, action: .mark(.yellow)), id)
XCTAssertEqual(cards.items.count, 2)
```

- [x] **4.2 补输入边界。** `testCancelHasNoEffects` 断言未确认、点空白或切至书写时无新高亮、卡片、请求。`testBrokenIdentifierKeepsLineRects` 用两个同基线但文字层拆开的片段，保留原文并置核对标志。`testCrossPageAndMissingText` 断言跨页拖动保留起页有效范围，纯图片不造引文。`testAnchorRoundTripOnRotatedCrop` 校验位置经缩放还原，错配只定位旧矩形。
- [x] **4.3 先测快捷选择。** `testStillTipOpensWithoutMove` 在无压力且没有新触点时推进至 349 和 350 ms，分别断言隐藏和出现。`testRelativeForceOnlyOpensMenu` 检查压差 0.14、0.16 与 79、80 ms 边界，初始重压、估计值、预测值、恒定压力都不能单独触发。菜单出现时尚未提交。
- [x] **4.4 补取消和命中测试。** `testLiftOverLastTargetCommitsOnce` 复现进入标记、移动到解释、松笔、重复结束，断言同一锚点仅一次解释。`testOutsideLiftKeepsSelection` 验证从按钮滑出不提交。`testFinalSampleDeterminesButtonEvenIfMoveWasCoalesced` 以抬笔落点确定按钮。`testExtendingFreshMarkOffPageRestoresOriginalBeforeExplaining` 验证拖柄越界后仍在原卡展开解释。`testResumeDragResetsDwell` 验证慢拖继续选文。`testStaleTimersAndLateForceIgnored` 覆盖旋转、翻页、切书、切模式、取消后出现新选区。`testNoRoomStillMarksOnLift` 保证按钮不压在笔尖上。书写与套索事件不进入这套逻辑。
- [x] **4.5 跑红灯。** `run_vibe_reader_tests -only-testing:VibeReadingTests/SelectionControllerTests -only-testing:VibeReadingTests/ChapterCardsTests -only-testing:VibeReadingTests/PencilChoiceStateTests`，预期重复建卡、错误合并、菜单时序或误提交断言失败。
- [x] **4.6 连接选文。** Pencil 手势限定触点类型，手指长按辅助选文。点词走 selectionForWord，拖选走起止点选取，端点可调。临时选区使用单套菜单和拖柄，避免叠出系统菜单。用 PDFSelection 的页内范围、selectionsByLine 与 bounds 提取锚点。相同基线被分段、文字与范围回读冲突则显示「请核对原文」，不重写符号。
- [x] **4.7 接入[图 1b 滑选](../../design/2026-12-15/ipad-reader-p1/01b-pencil-action.png)。** 在有效选区延迟 350 ms 或可靠压力比本次基准高 0.15 达 80 ms 时显示菜单，移动超过 6 pt 重计。一次触点由同一个识别器跟踪。菜单在阅读区以至少 44 pt 的独立目标命中，随手势高亮。普通抬笔直接标黄，滑到「解释」抬笔打开同卡对话。滑入按钮又滑出则保留临时选区。空间不足时松手再显示菜单。失焦等取消路径同步清除计时和令牌。阈值集中在一处，按 C4、C5 调整。
- [x] **4.8 存卡和回看。** 点按和滑选经同一入口按键复用原卡并原子写入 ReaderRecord。按页、位置、稳定 ID 排序。列表按本章过滤，点卡片定位原文。已标记色绘制在独立层，不修改源 PDF。点击已有高亮可换色、取消标记或打开相同卡。拖柄只调整本次新建的纯标记。解释先进入对应卡片，下一任务补全对话。自此所有卡片、视口和草稿写入都通过同一个 ReaderSession 的最新记录生成下一修订，禁止异步操作拿过期整份记录回写。
- [ ] **4.9 复跑 4.5 至通过。** 手查图一、图 1b、B2 和 C3–C6 的选文部分。两处 stride 各能回到对应位置。读取任务 3 的旧存档时默认空集合且墨迹不丢。
- [x] **4.10 提交。** `feat(cards): 支持一次落笔选文并在同卡标记或打开解释`。

### Task 5 · 在原卡展开和收起模拟对话

**Files**
- 创建 `ios/VibeReading/Cards/{CardConversation,LocalExplanation,ConversationPane}.swift`。
- 修改 `ios/VibeReading/Cards/{ChapterCards,CardList}.swift`、`ios/VibeReading/App/{ReaderScreen,ReaderSession}.swift`、`ios/VibeReading/Storage/ReaderRecord.swift`。
- 测试 `ios/VibeReadingTests/{CardConversationTests,LocalExplanationTests}.swift`。

**Interfaces**
- 使用任务 4 返回的 UUID。`ExplanationRequest` 含 `bookID: String`、`cardID: UUID`、`requestID: UUID`、引文和可选问题。`ExplanationProviding.reply(to: ExplanationRequest) async throws -> String` 只有本地实现与可控制返回顺序的测试替身。
- `CardConversation` 保存 messages、draft 和 pendingID。主线程 `ReaderSession.openExplanation(cardID: UUID)`、`sendFollowUp(cardID: UUID)`、`closeConversation()` 切换 `Sidebar.cards` 与 `Sidebar.conversation(UUID)`。回复由书、卡、请求三重匹配写入。

- [x] **5.1 写失败测试。** `testReplyWhileOtherCardIsOpen` 用手动恢复的异步替身，依次打开 A、重复点击 A、保留 A 草稿、收起、打开 B、最后让 A 成功。检查 A 请求仅一次、B 不受影响。

```swift
XCTAssertEqual(requestsForA.count, 1)
XCTAssertEqual(session.sidebar, .conversation(bID))
XCTAssertEqual(aConversation.draft, "还有一点")
XCTAssertEqual(aConversation.messages.last?.text, "A 的模拟解释")
XCTAssertTrue(bConversation.messages.isEmpty)
```

- [x] **5.2 写失败分支。** `testPencilPreviewMakesNoRequest` 分别输入预选、滑出、取消、一次有效抬笔和重复结束，断言请求累计数依次为 0、0、0、1、1。`testRetryDoesNotDuplicateQuestion` 断言失败后重试只替换请求标识，旧结果忽略，用户问题只有一条。`testRestoreUnsentDraft` 从磁盘恢复历史、草稿与列表位置，未完成请求改为可重试，不自动发起。`testUnsupportedExcerptIsExplicit` 断言陌生引文显示「此选段暂无模拟解释」。`testLateReplyPreservesNewPosition` 检查向后翻两页再收到上一卡的回答，重开后仍停在新位置。
- [x] **5.3 跑红灯。** `run_vibe_reader_tests -only-testing:VibeReadingTests/CardConversationTests -only-testing:VibeReadingTests/LocalExplanationTests`，预期请求归属或草稿断言失败。
- [x] **5.4 写本地脚本。** 对自制样本中的 “The targets are shifted by one token.” 和示例章包含 “Figure 2.13” 的选文提供明确标注的教学例子。匹配「步长是 2 呢？」演示第二轮。将图二的 A、B、C、D 说明标为「举例」，代码里的 stride 可用「步长决定下一组从哪里开始」作为单独脚本。固定文案仅表示示例，不引用无依据的页码。未知问题不给伪造答案。无 URLSession 或远程 SDK。
- [x] **5.5 接入图二。** 面板替换列表，展示引用、「模拟解释」、「回到原文」、消息和输入框。记录列表首卡 ID、偏移与正文位置。收起恢复，主动翻页后不回跳；切书后原结果不得回写新书。草稿与已发送消息分开持久化。
- [ ] **5.6 复跑 5.3 至通过。** 飞行或离线环境用本地文件执行 B1、B3、C4–C6，检查键盘收放不改写页内坐标、图一到图二再收起只新增一张卡。
- [x] **5.7 提交。** `feat(cards): 在原卡连续查看模拟解释并恢复历史和草稿`。

### Task 6 · 主动收录一组手写并可单独更新

**Files**
- 创建 `ios/VibeReading/Ink/{StrokeSelection,InkAttachment,LassoOverlay}.swift` 和 `ios/VibeReading/Cards/AttachmentEditor.swift`。
- 修改 `ios/VibeReading/Ink/{InkCanvas,InkPalette}.swift`、`ios/VibeReading/Cards/{ChapterCards,CardList}.swift`、`ios/VibeReading/App/ReaderSession.swift`。
- 测试 `ios/VibeReadingTests/{StrokeSelectionTests,AttachmentEditorTests}.swift`。

**Interfaces**
- 使用当前画布几何和源 PageKey。`StrokeSelection.indices(in: PKDrawing, polygon: [CGPoint], geometry: PageGeometry) -> IndexSet` 接收同一画布坐标中的多边形。输出整笔索引。
- `InkAttachment` 含 id、PageKey、原页区域、PageGeometry 和选中笔迹的 Data。新增 `CardSource.ink(PageKey, CGRect)`。附件属于卡片副本，不保存指向整页绘图文件的共享可变引用。
- `AttachmentEditor.applying(_ change: AttachmentChange, to cards: ChapterCards) throws -> ChapterCards` 返回待写入副本。动作是新建、追加到 cardID 或替换指定 cardID 与 attachmentID。替换保留原附件 ID，拒绝不存在的目标。写入成功才发布新集合。

- [x] **6.1 写失败测试。** `testWholeStrokesOnly` 构造一笔内部、一笔穿线、一笔变换后落在外部、一个内部点。断言只取第 0、3 笔。`testOffPageStrokeRejected` 断言越出页框的笔画不可暗中写入附件。`testCancelledLoopDoesNotMutate` 比较卡片数和原绘图。
- [x] **6.2 验证独立更新。** `testCopyKeepsPencilAttributes` 复用任务 3 的合成笔，按原始笔画复制，核对原始控制点、压力、倾角、方向、颜色和变换，确认命中测试的采样点未写回。`testTwoCardsShareNoMutableInk` 先分别提取到两张卡，再清空原页，仅更新第一张附件。另写 `testFailedReplaceKeepsPreviousValue`，注入文件写失败、确认前取消或目标已消失，原有两卡均不变。

```swift
XCTAssertEqual(updatedA.id, originalA.id)
XCTAssertEqual(updatedA.attachments.first?.drawingData, replacement.drawingData)
XCTAssertEqual(updatedA.conversation, originalA.conversation)
XCTAssertEqual(updatedB.attachments, originalB.attachments)
XCTAssertEqual(sourceAfterErase.strokes.count, 0)
```

- [x] **6.3 跑红灯。** `run_vibe_reader_tests -only-testing:VibeReadingTests/StrokeSelectionTests -only-testing:VibeReadingTests/AttachmentEditorTests`，预期误选笔画、连带更改或错误覆盖断言失败。
- [x] **6.4 实现图三到图四。** 套索开启时禁用画布绘制，仅收一条 Pencil 轨迹。按设计的采样、变换与全包含规则高亮整笔，空选或取消回到原工具和颜色。用 `PKDrawing(strokes:)` 复制所选笔画，切勿把整页私密批注打包进副本。
- [x] **6.5 实现主动提取和更新。** 显示「生成卡片」「加入已有卡片」「取消」，选已有卡后对有附件的卡再提供追加或指定「更新到卡片」预览。确认前不发布变更。保存后回到原位置，原墨迹继续可编辑，卡片可跳到手写区域。失败保留预览和原始附件，允许重试。
- [ ] **6.6 复跑 6.3 至通过。** 在真机执行 B4、C3 的套索部分与 C7，核对同一页未选中的私人笔迹不出现在任何卡片副本。检查从卡片跳回已擦除原迹的位置。
- [x] **6.7 提交。** `feat(ink): 仅提取所选手写并独立更新指定附件`。

### Task 7 · 回归整章流程，记录真机证据

**Files**
- 创建 `ios/VibeReadingUITests/ReaderJourneyTests.swift`、`ios/VibeReadingTests/ReaderJourneyTests.swift`。
- 修改 `ios/project.yml`、`ios/Fixtures/SamplePDF.swift`、`ios/VibeReading/App/{VibeReadingApp,ReaderScreen}.swift`、`ios/VibeReading/Cards/{CardList,ConversationPane}.swift` 和 `PROJECT_STATUS.md`。
- 对照 [A、B、C 三组走查与新手观察](2026-12-15-ipad-reader-field-check.md)。

**Interfaces**
- Debug 使用启动参数 `-vr-fixture fresh` 创建隔离的自制 PDF 和已存卡片，`-vr-fixture resume` 从同一测试目录重开。禁止读取、重置任何真实书籍。Release 不包含入口。自动化通过稳定标识操作界面，Pencil 与手掌由真机验证。
- 新增 VibeReadingUITests target、宿主 VibeReading 和 scheme test action。单测以任务 1–6 的真实存储和模拟服务跑一次完整跨次流程。

- [x] **7.1 写失败测试。** 单测 `testResumeAcrossChapterBoundary` 读到第 2 章、存两张卡和一页墨迹，释放会话重开，跳至第 3 章再回来。断言页码、卡片 ID、草稿、颜色和笔迹均保持。UI 用 `testCardDraftSurvivesRelaunch` 测已有卡展开、收起与重开。不要模拟 Apple Pencil。

```swift
let app = XCUIApplication()
app.launchArguments = ["-vr-fixture", "fresh"]
app.launch()
app.buttons["card.sample"].tap()
XCTAssertTrue(app.staticTexts["chat.local"].waitForExistence(timeout: 3))
let input = app.textFields["chat.draft"]
input.tap()
input.typeText("stride 2")
app.buttons["chat.back"].tap()
XCTAssertTrue(app.staticTexts["reader.saved"].waitForExistence(timeout: 3))
app.terminate()
app.launchArguments = ["-vr-fixture", "resume"]
app.launch()
app.buttons["card.sample"].tap()
XCTAssertEqual(app.textFields["chat.draft"].value as? String, "stride 2")
```

- [x] **7.2 跑红灯。** 新增两类测试和 target 后运行 `run_vibe_reader_tests -only-testing:VibeReadingTests/ReaderJourneyTests -only-testing:VibeReadingUITests/ReaderJourneyTests`。读档行为或界面断言应失败，找不到 scheme 不算测试。
- [x] **7.3 补齐可测入口。** 只在 Debug 构建允许测试数据根目录和合成页。让用户可见的「已保存」只在本次草稿及卡片最新修订得到确认后出现，未保存时不可命中成功标识。补齐各控件的无障碍标识和中文标签，确保测试不依赖屏幕坐标。
- [x] **7.4 全量复跑。** `run_vibe_reader_tests`，确认单测和 UI 两个套件均实际执行并通过。运行下列无签名构建后检查 Release 包内没有示例书、真实书、测试入口或密钥。

```sh
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$VR_DERIVED" CODE_SIGNING_ALLOWED=NO build
```

- [ ] **7.5 真机运行。** 任务 2、3 也用本步骤。运行 `xcrun devicectl list devices`，确认真机可用。用 Xcode 打开生成工程，选已授权的本地签名配置、对应 iPad 和 Debug scheme，再运行。真机从「文件」选择本地样本，不把原书打进 App。新手观察安排在快捷手势教学之前。完成 A1–A5、B1–B6、C1–C7，按实际设备与笔分开记录。第二代需兼容的 iPad，当前 Air（M3）只可验收 Pro 或 USB-C 款。未连接笔、设备不可用、签名或招募未就绪时分别记阻塞，不能代填通过。
- [x] **7.6 交付。** 项目状态记录提交、命令、测试计数、真机与笔型、双击偏好、滑选与普通点按的落笔次数和用时、误触次数、最大漂移、恢复和新手观察结果，明确已测和未测。失败先定位、补直接回归、修复再复测。执行 `git diff --check`，仅提交本项工程和测试变动，状态文件保留既有交接内容。提交 `test(reader): 覆盖整章跨次阅读与卡片草稿恢复`。

## 交接判断

主流程可交付需要任务 1–7 的可运行版本、真机自动化结果和现场走查记录。未在第二代实笔上测试时，须单列第二代未验证。书页错位、丢笔、串卡、修改源文件或错误覆盖均须修正。招募未完成时只报告功能实测结果，不能推断新手已能独立完成。不据此推断 AI 效果或宣布三种格式全部支持。

| 设计要求 | 自动检查 | 真机或观察 |
|---|---|---|
| 本地完整章、原件不变、跨次继续 | 1、3、7 | A1、A5、B5、B6 |
| 笔与手势隔离、页坐标、书写恢复 | 2、3 | A2–A5 |
| 原生压感、倾斜、双击与数据保真 | 2、3、6 | C1–C3、C7 |
| 选后操作、同卡与出处、滑选和取消 | 4、5 | B1、B2、C4–C6 |
| 模拟解释、草稿与回复归属 | 5、7 | B1、B3 |
| 主动提取、独立更新、失败不覆盖 | 6 | B4、B6 |
| 真实新手能否完成 | 无法由单测证明 | 3 人观察，逐人记录 |
