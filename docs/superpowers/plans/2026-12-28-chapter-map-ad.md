# 章节脑图 A 与 D Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 在查看材料时使用轻量双栏脑图，在写字板旁显示同一章的轻线条线索图。

**Architecture:** 用现有画布的布局、命中与相机坐标绘制两种外观。保持底层折线路由，增加避障后的显示曲线。完整卡面和讲解线索分别取值，左右区域沿用同一讲解会话。

**Tech Stack:** Swift 6、SwiftUI、Core Graphics、PencilKit、XCTest、XcodeGen。

**Spec:** [设计与验收](../specs/2026-12-28-chapter-map-ad-design.md) · [原稿 A 和 D](../../design/2026-12-28/chapter-map-ad/README.md)

## Global Constraints

- 维持 Swift 6、iPadOS 18、现有 SwiftUI 与 PencilKit，不引入依赖、设备权限、网络调用或存档字段。
- A 用于完整材料，D 用于引导讲解和窄窗线索。两者共用原卡、分支、关系、画布坐标和命中规则。
- D 的卡片正文和朗读只取 OutputGuide 的线索与安全位置。未主动打开提示或材料时，不展示摘录全文、答案、备注、笔迹、识别结果和摘要。
- 保留原书、个人和 AI 的真实出处、选中状态、折叠、拖动、回跳与辅助功能。对比无方向，AI 建议用虚线，已采纳仍标 AI。
- 只用自制材料、临时目录和 Mac 定向测试、离屏检查、通用 iOS 无签名编译。不占用 iPad，不使用模拟器，不访问个人资料或真实服务。

## Review Focus

1. 末尾折叠小节、穿过中间通道的标签或被拖动的卡片仍与正确节点连接，曲线不穿卡。
2. 讲解的可见卡面、辅助功能和关系端点不会因个人问答、笔迹及 AI 信息并存而泄露材料。
3. 缩小、深色或窄窗时能看清关系来源、选中和折叠状态，节点可命中。
4. 长标题、没有标题、同页多卡、坏笔迹、已采纳补充和未答问题保有可核对来源。
5. 打开完整材料再返回、拖动分隔、换卡后读卡，能继续当前卡和讲解。

**工作约定**

- 执行前设 `RUN=$(mktemp -d)` 或复用协调人分配的空闲临时目录。定向测试用 `swift test --package-path ios --disable-swift-testing --scratch-path "$RUN/mac" --jobs 3 --filter 'ChapterMap|Output(Guide|Journey|Draft)Tests|OrganizationAdoptionTests.testOutputCatalogCountsChaptersAndDoesNotMakeAnotherBookCurrent'`，开发中的红灯可只过滤对应类。使用 XCTest 验证实际数据和动作。
- 涉及 SwiftUI 的每一步使用临时副本 `mkdir -p "$RUN/app" && cp -R ios "$RUN/app/" && xcodegen generate --spec "$RUN/app/ios/project.yml"`，再运行 `xcodebuild -project "$RUN/app/ios/VibeReading.xcodeproj" -scheme VibeReading -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath "$RUN/device" -jobs 3 CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO build-for-testing`，只要求编译成功。不要复制已经生成的工程或旧代码。
- 一名实施代理负责一个任务，先红后绿再自查、定向提交、交独立代理检查规格及质量。协调人统一更新计划、项目状态、Mac 离屏检查和验证小结。

---

### Task 1: 在原画布上安全地绘制柔和分支

**Files:**
- Modify: `ios/VibeReading/Organization/ChapterMapLayout.swift`
- Create: `ios/VibeReading/Organization/ChapterMapStroke.swift`
- Test: `ios/VibeReadingTests/Cloud/ChapterMapLayoutTests.swift`

**Interfaces:**
- Consumes: `ChapterMapLayout.Branch.points`、`frames`、`topic`、`relations` 及现有网格避障。
- Produces: 每条 `ChapterMapLayout.Branch` 可读 `stroke: CGPath`，坐标为画布点。SwiftUI 使用 `Path(branch.stroke)`。保留 `points` 供路由和现有回归使用，不让 CGPath 破坏 Sendable。

- [x] **Step 1** 复用 `chapter(_:depths:)` 给对称两节、后续小节、移动、单节、标签遮挡和嵌套分支添加实际路径回归。以 CGPath 的元素或描边采样验证首排有两条从章题底部到各节顶边的平滑曲线、沿途不穿其他节点和关系标签，后续支、组和叶子的线有接点。不能只检查原折线。折叠与临时拖动以最终几何为准。
- [x] **Step 2** 运行 `ChapterMapLayoutTests` 先看到旧折线不能满足首排的端点或曲率。接口尚不存在时可先让属性仅返回旧折线，再验证断言失败。
- [x] **Step 3** 仅在首排自由走廊足够时从章题底部用三次曲线接入标题上边。沿留白收圆其他分支，可合并连续同向段。若路径被手动位置或标签挡住，沿用经避障的安全路径。复用排版阶段的几何结果，不在绘图帧里遍历全图避障，不变更语义线、布局尺寸、点选或保存坐标。避免造成全图两两扫描。
- [x] **Step 4** 定向组转绿。核对空章、单列、多级、平行关系、异动重排、拖动预览与大章测试。
- [x] **Step 5** 执行 `git diff --check`，仅暂存上列文件，`git commit -m "为章节主干与分支生成沿留白弯曲的安全路径"`。

### Task 2: 绘制章题、分组层级与语义关系

**Files:**
- Modify: `ios/VibeReading/App/ChapterMapNodes.swift`
- Create: `ios/VibeReading/App/ChapterMapStructure.swift`、`ios/VibeReading/Map/ChapterMapStyle.swift`
- Test: `ios/VibeReadingTests/Cloud/ChapterMapInteractionTests.swift`

**Interfaces:**
- Consumes: `ChapterMapLayout.Branch.stroke: CGPath`、`ChapterMapPresentation`、`ChapterMapReview`、`OutputGuide?`、`ChapterMapScene.hit(_:)`。
- Produces: `ChapterMapStyle(guided: Bool, scheme: ColorScheme)`，可读 `guided: Bool`、`paper: Color`（卡纸）、`canvas: Color`（背景）。`ChapterMapNodes` 初始化和坐标变换不变，继续在此处挂载节点与折叠动作，保留第三步替换的卡片分支。`Map` 中的样式保持可由 Mac 包直接测试，视图在 App 中。

- [x] **Step 1** 新增覆及两种模式与深色下语义线外观、方向和朗读的实际测试。检查建议虚线、已采纳实线且身份不同、对比无箭头、方向关系单箭头，指引朗读仅安全线索及真实归属。用相同位置点击折叠前 48 点和关系标签，分别应命中原节点开关与原关系。验证缩小和深色时各状态仍有文字或非颜色区分。
- [x] **Step 2** 先在 `ChapterMapInteractionTests` 验证旧的引导关系缺出处或展示策略不满足原稿，再按行为实现，避免只测某个静态颜色常量。
- [x] **Step 3** 对照两张原稿。A 用浅纸、深青书本章题、杏橙和海绿分支、轻节标题底、细侧线。D 用淡蓝点纸、蓝色线描书本和书签、局部浅蓝笔触、橙蓝细分支、无框小节。画布随窗口裁剪，点纸按可见区域有限绘制。保留真实标题和页码，折叠箭头、数量、AI 主题、人工改名、待核对与摘要。压低默认组标题视觉重量，用引线呈现分组，去掉重叠大底框。引导不显示摘要。保持原卡内容和工具栏交给后续任务。
- [x] **Step 4** 绘制 `Path(branch.stroke)`，关系沿已有路线。青色个人、紫色建议、蓝色已采纳，轻标签与细端点，不能丢失归属、方向或让连线穿字。支持概览模式和深色。保留所有辅助功能动作、选项、命中边界和拖动预览。对长标题和紧凑字号留出数量空间。
- [x] **Step 5** 定向组及通用编译通过，核对 SwiftUI 应用确实引用测试的样式和朗读结果。`git diff --check` 后仅暂存上述文件，`git commit -m "按材料和讲解场景区分章题、分组与关系线"`。

### Task 3: 让完整卡面能核对，线索卡不泄露答案

**Files:**
- Modify: `ios/VibeReading/App/ChapterMapNodes.swift`、`ios/VibeReading/Output/OutputGuide.swift`
- Create: `ios/VibeReading/App/ChapterMapCardFace.swift`、`ios/VibeReading/Map/ChapterMapCardContent.swift`
- Test: `ios/VibeReadingTests/Cloud/ChapterMapReviewTests.swift`、`ios/VibeReadingTests/Cloud/OutputGuideTests.swift`

**Interfaces:**
- Consumes: `ChapterMapStyle(guided:scheme:)` 的 `paper`、`ChapterMap.Card`、`ChapterMapReview.cardHeaderLabel(_:level:)`、`OutputGuide.clue(_:)`、`OutputGuide.spokenClue(_:)`、`InkPreview(copy:height:)`。
- Produces: `ChapterMapNodes` 对外不变。完整卡面和线索卡由可验证的不同展示输入驱动。讲解卡的 SwiftUI 视图仅接收不含原卡的安全线索、样式与选择状态。

- [x] **Step 1** 用原卡和真实线索构造回归。覆盖未改标题的原书划线、同标题摘录、个人改名及备注、附件和问答并存、未答、手写为主的卡、不可解码副本、已采纳补充。提问、未发送草稿、长原文、AI 答案、备注与手写同在一张卡时，D 只允许现有线索和实际来源、页内位置；不展开时不得从视图或朗读取得其他内容。核对无标题、长中文与同页同词来源不串卡。
- [x] **Step 2** 先运行 `ChapterMapReviewTests|OutputGuideTests` 验证旧材料或线索投影不满足来源、去重或信息隔离要求，记录红灯。
- [x] **Step 3** 在构造线索时同步取得实际线索类别，提问来自已收录读者问题，补充仍标 AI。避免重复扫描对话或通过文本猜来源。D 卡片以小图标和出处、显眼短线索和页码呈现，选中态有明晰轮廓与非颜色指示。概览保持可辨，显示和朗读不走完整卡面代码。
- [x] **Step 4** A 用轻浮白卡、细边、短标题、少量真实材料和底部来源页码。划线只点亮确有标记的原句。保持匿名标题退路，优先标题和有效内容，不把提问当作原文。保留个人备注、已收录的手绘缩图、待核对、未答、附件和对话数量、AI 已采纳。缩图只在可见的详细手绘卡按需加载，复用现有副本预览和白底墨色，坏副本仍有来源与详情入口。禁止从草稿、未采纳数据或演示内容填充。维持 264 × 152 画布点内的分层，限定行数，避免截掉底部出处。深色和缩小后仍可点读、听读。
- [x] **Step 5** 定向组及通用编译通过。核对 `map.card`、`output.clue`、微调、选中和点击动作，再执行 `git diff --check`，仅暂存上列文件，`git commit -m "区分原卡内容和讲解线索并保留来源与手绘"`。

### Task 4: 打磨窄窗、展开材料与读卡操作

**Files:**
- Modify: `ios/VibeReading/App/ChapterMapCanvas.swift`、`ios/VibeReading/App/OutputGuideView.swift`、`ios/VibeReading/App/ChapterMapWorkspace.swift`、`ios/VibeReading/Organization/ChapterMapInteraction.swift`
- Test: `ios/VibeReadingTests/Cloud/ChapterMapInteractionTests.swift`、`ios/VibeReadingTests/Cloud/OutputGuideTests.swift`、`ios/VibeReadingUITests/OutputWorkspaceTests.swift`

**Interfaces:**
- Consumes: `ChapterMapStyle(guided:scheme:)` 的 `canvas`、`ChapterMapCanvas` 原有 `selected` 和 `guide`、`ChapterMapViewport`、`OutputViewState`、既有 `materials` 与 `output.return`。
- Produces: `ChapterMapInteraction.readable(in:preferredCardID:)` 允许 `preferredCardID: UUID? = nil`。保留 `map.*`、`output.*` 标识及既有进入、返回和提示记录路径。

- [x] **Step 1** 先给换起点后按读卡、已折叠或消失的目标、全景缩放与窄窗往返添加真实画布坐标回归。验证讲解中读卡优先当前可见起点，未选卡或目标隐藏退到首张可见卡，空图退到章题。核对更新宽度保留缩放与可见中心，全景继续适应。给现有合成样书的界面用例增加缩放、材料、大纲、返回恢复及不创建草稿的可观察断言。
- [x] **Step 2** 用 `ChapterMapInteractionTests|OutputGuideTests` 确认旧实现只读第一张，无法定位换过的起点。界面用例只编译，不能作为运行通过证据。
- [x] **Step 3** 实现优先目标并从讲解画布传入选择。缩放比例、减加、适应和读卡在浅色或深色画布下方组成靠左轻量工具组。不要盖住节点或触摸层。按钮至少 44 点高且可命中，窄至 280 点仍可操作。紧凑时图标提供中文辅助说明。保留原有 100% 读卡和中心缩放语义。标题行让脑图与大纲切换和「关系与提炼」在各自宽度可用，不移除版本信息和只读提醒。
- [x] **Step 4** D 的「查看材料」保留中文和展开符号，复用既有回调。保持引导、临时折叠、换起点、提示与原稿恢复。小章尽量先见完整两支，内容过密时沿用定位习惯。不得新开会话或改变写字板、录制和提示记录逻辑。
- [x] **Step 5** 运行定向组和通用编译，核对画布及按钮没有重复无效入口。`git diff --check`，仅暂存此任务文件，`git commit -m "收紧脑图工具并在分屏读卡时定位当前起点"`。

---

## 交付验证

协调人以同一份临时自制章节离屏检查实际 SwiftUI 视图。在完整和引导中对照原稿，核对手写、两种关系、低缩放、长标题、窄窗和深色。最终以已提交代码执行定向 Mac 测试与通用 iOS 编译，记录结果与真机缺口。逐步审查后再独立审查全分支。

### 四项独立审查后的验证

截至 `bfaba34`。在 Mac 上从本分支的 `ios` 目录按前述过滤条件运行 XCTest。Debug、Release 各通过 130 项，均无失败。第三步审查发现短句暴露原句和缩略卡把原文读成提问。先用自制样章复现，再由 `98eb45e` 和 `e501f0f` 修正，两处复查通过。

| 场景 | 本轮证据 |
| --- | --- |
| 结构和连线 | 用 8、48、160、160、640 张卡，分别带 0、8、8、64、0 条跨卡关系。以实际 2 点和 1.3 点描边计算，稳定布局中的章节分支均未穿过无关节点和关系标签。 |
| 预览与保存 | 同时挡住首排曲线和原折线时，拖动中的临时线可能经过卡片背后。松手后重新寻路。实测节点不重叠的挡路样例，最终路径已避开卡片。 |
| [完整材料与讲解](../../design/2026-12-28/chapter-map-ad/README.md) | 同一临时样章分别检查有无标题、提问、备注、划线、长标题、原迹、坏副本、AI 主题与已采纳补充、移动和折叠。替换回答、备注、摘要和笔迹等内容后，浅色、深色、窄栏的 12 组线索图逐字节一致，材料图随内容变化。 |
| 工具与读卡 | Mac 离屏检查 17 个常规场景与 12 个长标题、大倍率场景。203 个按钮布局均至少 44 × 44 点，未超出边界或与画布、分隔线操作区重叠。切换起点后，280 × 465 点的画布中，读卡倍率为 100%，所选卡中心位于 (140, 232.5)。 |
| 通用编译 | 从 `git archive HEAD ios` 的临时副本生成工程，用前述无签名 Debug `build-for-testing` 编译通过。应用、单元测试、界面测试三目标提示跳过 AppIntents 元数据提取，未新增框架依赖。 |

在 Mac 对照界面时用 SwiftUI `ImageRenderer`，详见[图像说明](../../design/2026-12-28/chapter-map-ad/README.md#图像说明)。全部为自制材料，未访问用户书库、密钥和真实服务。未使用模拟器，未占用 iPad。设备上的触摸、VoiceOver、异步原迹、真实分屏往返、草稿恢复与大章流畅度尚未验证。界面用例只编译，未运行。

### 整分支审查与复核

审查范围 `04ec980..82f2ed3`。`b17174e` 集中处理以下六项。另一位审查者逐项复核修正差异，六项均通过，未发现修正引入的新问题。

| 问题 | 修正与复现 |
| --- | --- |
| 附手写的摘录显示成手写卡 | 从原卡判断出处和页码，附件仍影响起点排序。第二页的原书摘录带有第一页的手绘时，卡面、朗读和关系端点都以第二页为准。 |
| 大章节全景小字过密 | 在两种视图给同一来源的卡改名。14%、24%、27% 的卡面一致，28%、40%、65%、85% 的卡面随标题变化。远景保留来源图标与选中标志。见[48 张卡的全景](../../design/2026-12-28/chapter-map-ad/overview-mac.png)。 |
| 分屏小节折叠箭头偏浅 | 箭头改用同一分支较深的文字色，浅色和深色均检查。 |
| 地区改变时倍率断言误报 | 复现法语地区百分号前有空格、土耳其语地区百分号在前。本条界面用例指定 `zh_CN`，不改变应用的地区格式。 |
| 查看材料返回后卡片错位 | 只在当前讲解保留临时折叠。用每节 6 卡、共 8 节的样章收起第一节，再看第三节第二张卡。旧布局重建后，卡片中心纵坐标从 232.5 变成 868.5，超出 465 点高的窗口。修正后重新载入同一份材料，卡片中心仍在 232.5。已保存的脑图和新讲解不继承临时折叠，材料里主动改过的展开状态优先。 |
| 拖动时两条路径都被挡住 | 保留拖动期间的临时线，补测松手及稳定布局的实际描边，卡片位置未被改动，重排后连线已绕开。 |

#### 最终验证

以 `b17174e` 重新编译并更新[六张实现样例](../../design/2026-12-28/chapter-map-ad/README.md)，当时后续的 `5079913` 只改文档与样图。PR 阶段的修正和复验见文末。

- Mac 定向 XCTest 在 Debug 和 Release 各通过 135 项，零失败。两组通过的用例名一致，包含此前 130 项以及来源、折叠箭头、拖动后避让、临时折叠往返和材料新状态优先这五项回归。
- 常规 17 组、长标题、大字号和大倍率 12 组、深色 6 组，共 35 组离屏布局。245 个按钮位置至少 44 × 44 点，均未溢出或与相邻工具、分隔操作区和画布重叠。12 组讲解对照逐字节一致。手绘局部的提问文字和四处页码均有绘制。
- 重测上面的五种章节规模。稳定路径与无关节点、章题或关系标签的描边相交数均为零。两个方向都被遮挡时，保留轻量临时线，避免每帧计算完整路径。在 Mac 上用 160 张卡、64 条关系的合成样章，完整布局 4 次平均约 274 毫秒，临时布局 10 次平均约 2.6 毫秒。仅作两种计算量的对照，真机帧率待测。
- 从同一提交导出 `ios` 生成临时工程，通用 iOS 无签名 Debug `build-for-testing` 与 Release `build` 成功，Release 应用为 arm64。分别有 3 条和 1 条跳过 AppIntents 元数据的提示。iOS 界面用例及平台专用渲染用例只编译，未运行。

### 真机待验

1. 用独立验证版的自制样章运行 [讲解往返用例](../../../ios/VibeReadingUITests/OutputWorkspaceTests.swift)。换到第二张卡，读卡、缩放、打开材料、切到大纲再返回，核对选卡和倍率。仅查看时不生成空草稿。
2. 在多节样章临时收起首节，定位后面的卡片。打开材料、切换自由讲解、收放窄窗线索后逐次返回。核对折叠与原稿，不应改变已保存脑图。
3. 用实笔在分隔线旁书写，再分别拖分隔线、缩放并点击工具栏。用 VoiceOver 分辨原卡位置、个人关系与 AI 建议，同时检查深色显示、异步手绘和大章节手势跟随。
4. 用「键入」写下第一份讲解，放大左栏后放弃草稿。确认新写字板和脑图一起回到首次打开的状态，完成按钮禁用。

## PR 合并前复验

2026-12-30 00:48，对应 [PR #26](https://github.com/anbulang/vibe-reading/pull/26) 的 `0e438b9` 源码。基于 [PR #25](https://github.com/anbulang/vibe-reading/pull/25) 的合并结果 `24b4e84`，原 A 和 D 的 33 个改动路径均保留，含 19 个 iOS 文件。再次核对了讲解的生命周期、异步换版、临时折叠、引用版次和短线索。

| 复验场景 | 回归结果 |
| --- | --- |
| 完整材料的概览朗读 | 28% 和 49.9% 时曾漏读卡面状态。卡面和朗读共用同一份状态文字，覆盖 27.9%、28%、49.9%、50% 和已答情况。讲解仍只读短线索。 |
| 临时折叠后续讲 | 8 节 48 张卡，首节临时折叠。旧逻辑重开后，选中卡的屏幕纵坐标从 232.5 偏到 868.5。新草稿对准卡片时按卡号和倍率恢复，也覆盖了宽窗边缘限位。手动平移、全景、隐藏选卡和旧草稿的绝对坐标保持原有含义。未新增存档字段，不保存临时折叠。 |
| 放弃首份草稿 | Mac 上用离屏 SwiftUI 小样复现了新稿沿用旧引导状态。引导图和写字板共用讲解 ID 后一起重置。另加输入、放大到 125%、放弃和重置的界面用例，只做了编译。 |

Mac 使用合成材料、临时存储、合成音视频和可控回调。分别设置 `config=debug` 和 `config=release`，`scratch` 指向独立临时目录。

```sh
swift test --package-path ios --configuration "$config" --disable-swift-testing \
  --scratch-path "$scratch/mac" --jobs 3 \
  --filter 'ChapterMap|Output(Guide|Journey|Draft|Lesson|Store|Recording|ReplayMovie)Tests|OrganizationAdoptionTests.testOutputCatalogCountsChaptersAndDoesNotMakeAnotherBookCurrent'
```

每个配置首轮通过 186 项，再用 `--skip-build` 各复跑 4 轮，逐轮比对测试名。原 A 和 D 的 158 项与 #25 的 64 项有 40 项重合，整合后再加 4 项。通用 iOS 无签名 Debug `build-for-testing` 和 Release `build` 成功，927 个单元和 95 个界面测试方法与源码一致。仅有跳过 AppIntents 元数据的提示。构建包含麦克风和录屏说明，无相机或照片库用途。

本轮未运行 iOS 测试、模拟器、全量回归或线上服务。[样例](../../design/2026-12-28/chapter-map-ad/README.md)仍是开发阶段的 Mac 离屏画面，真机手写、触控、VoiceOver、异步笔迹、录制与大章流畅度仍待验证。
