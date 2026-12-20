# Vibe Reading

面向新手的 AI 阅读 App：阅读完整章节，通过标记、选段解释和手写形成理解，再到独立的「输出」空间用自己的话讲清楚。

首发平台为 **iPad**，优先验证手写笔体验。[第一阶段原型](ios/project.yml)已可运行。开发路线和验收条件见 [7 条 GitHub Issue](https://github.com/anbulang/vibe-reading/issues)。真机自动化、实笔及新手观察的进度分别记录在[项目状态](PROJECT_STATUS.md)。

## 第一阶段 · iPad 阅读原型

[标黄与极光紫对比](docs/design/2026-12-16/ipad-reader-p1/aurora.png) · [选文菜单](docs/design/2026-12-16/ipad-reader-p1/selection.png) · [早期静态稿](docs/design/2026-12-15/ipad-reader-p1/README.md) · [Apple Pencil 操作图](docs/design/2026-12-15/ipad-reader-p1/Vibe-Reading-Apple-Pencil-Guide.pdf) · [技术选型](docs/superpowers/specs/2026-12-15-ipad-reader-prototype-design.md) · [开发计划](docs/superpowers/plans/2026-12-15-ipad-reader-prototype.md) · [真机走查](docs/superpowers/plans/2026-12-15-ipad-reader-field-check.md)

从「文件」打开一份可复制文字的本地 PDF。阅读页左上角的「目录与文件」菜单可以进入书库、切换章节或打开其他 PDF。能识别的一级书签用作分章依据，缺少有效书签时保留整本连续阅读。

- **选文**　用笔点词或拖选，也可用手指长按。拖选时首尾默认选整词，松开即标黄并保存，侧栏保持原样。用两端拖柄可精调到字符。点「标记 🟡」可换色或取消标记。点「解释」在原卡打开本地模拟对话，草稿和历史留在卡内。
- **极光紫**　拿到解释后，默认高亮变为浅紫渐变，旁边有紫色星光。自己选过的颜色保留。紫色只表示有解释可回看，理解程度由读者自己判断。
- **双向定位**　在「选文」模式轻点已有高亮，侧栏会展开并滚到对应卡片。列表滚远后，再点同一处就能找回。直接点卡片，书页定位到原文，两侧用描边突出当前选择。窄屏下卡片浮窗会避开点选的文字，点卡片回到原文时浮窗收起。要进入对话，点「解释」或「继续对话」。
- **修改**　点卡片或对话右上角的「⋯」，可编辑标题和自己的备注、换色或调整选段。也可直接点书页上的旧高亮再拖动端点。精调后沿用原卡，旧问答保留当时的引文。
- **移除与撤销**　长按已有高亮，松手后点红色「删除」，或在卡片上点「⋯ → 删除卡片」，都能直接移除整张卡和对应高亮。10 秒内可在顶部点「撤销」，连续删除可逐张撤回，换书或退出后失效。「取消标记」只去高亮，有个人内容的卡片仍保留。附件旁的「⋯」可移除手写副本。纯手写卡须保留一份作为来源，整卡删除不影响原页墨迹。
- **书写**　切换到书写后用笔落墨，手指滚动和缩放。再次点击画笔可换笔种。撤销和重做作用于当前页的本次书写。套索圈住整笔后可生成卡片、追加或在对比后更新指定附件。擦掉原迹不会删除卡片副本。
- **保存**　原文件不变，应用内副本、页笔迹、卡片及阅读位置存于本机。看到「未保存，重试」请先重试，确认成功后再换书。遇到损坏的卡片或手写附件时保留原记录，以只读方式打开。删除 App 可能丢失本地记录。

停笔或轻加压后滑向按钮、压感、倾斜、笔身双击和手掌防误触待兼容设备实测。真实 AI、EPUB、网页导入、脑图和「输出」列在后续阶段。

## 本机 PDF 书库

在「目录与文件 → 书库」查看本机的书。标有「正在读」的书显示当前页，点它直接回到阅读现场。其他书显示上次保存的页码。点书续读时，会一起恢复该书的目录、缩放、卡片、对话记录和手写。启动时自动续读上一本，未打开书时也可从欢迎页进入书库。

首次打开书库默认显示网格。点「管理分组」旁的网格或列表图标，可切换大封面网格和小封面列表。搜索词、当前分组和书籍顺序保持不变，下次打开会沿用上次的视图。点封面或书名都可以续读。

点书目上方的「最近阅读时间」切换排序。每个选项都能调整方向，重新打开书库会记住上次选择。

- **最近阅读时间**　默认最近成功打开的书排在前面，也能选「由旧到新」。
- **书名**　按当前显示名升序或降序，升序时「读本 2」排在「读本 10」前面。
- **导入时间**　按首次导入这台设备的时间排序。重读或重导同一 PDF 保留首次导入时间。旧版未记录时用本机书籍目录的创建时间估计，无法确定的排在各自区段末尾。

封面取自本机 PDF 第 1 页，横版和旋转页面按原比例显示。加载中、首页全白或无法读取时，显示带书名的占位封面。封面只缓存在内存里，不联网获取，也不会把阅读时的笔记叠到封面上。详见[封面与视图切换](docs/superpowers/specs/2026-12-20-library-covers-design.md)。

点「导入 PDF」添加书籍。同一份 PDF 重新导入沿用原有进度。同名但内容不同的书各自保留，两种视图都用短标识区分。旧版没存下的书名会用 PDF 标题或「本地 PDF」加短标识代替。

在「搜索书名」输入书名片段。比如「窗口 ai」能找到「ＡＩ 与滑动窗口」。多个词用空格分开，顺序不限。点「全部」可切到「未分组」或自建分组，切换时保留搜索词。当前组没有结果时，点「在全部书籍中搜索」继续找。

点「管理分组 → 新建分组」创建分组。点组名，按书名查找并勾选多本书，点「保存」。换关键词不会取消之前的勾选。点组名旁的「⋯」可重命名或删除分组。**确认删除分组只解除归类，书籍、进度和笔记都会保留。** 详见[书名搜索与分组管理](docs/superpowers/specs/2026-12-20-library-search-groups-design.md)。

点书籍右侧的「⋯」整理这本书。

- **置顶或取消置顶**　书名前的图钉表示已置顶。可以置顶多本，置顶书排在匹配结果前面。置顶书和其余书各自按所选规则排序。搜索、切组或改名时仍然生效，启动时照常续读上一本。详见[置顶与排序](docs/superpowers/specs/2026-12-20-library-pinning-sorting-design.md)。
- **设置分组**　勾选一个或多个分组，也可以当场新建。点「保存」一起生效，点「取消」放弃本次改动。取消全部勾选后保存，这本书会回到「未分组」。同一本书只存一份 PDF，改名或重导仍保留分组。
- **重命名**　输入新书名，点「保存」。只改本机显示名，阅读位置、对话和最近阅读顺序保持不变。重导相同 PDF 仍用手动书名。未手动命名的书随导入文件名更新。
- **删除**　先核对书名，重名时再核对短标识。点「取消」保留整本书。确认删除会清除这本书的本机 PDF 副本、分组归属、阅读进度、手动分章、卡片、对话、草稿和手写。**此操作无法撤销。**「文件」中的原始 PDF 不受影响，删除后重新导入视为新书，不再置顶或归入原分组，导入时间重新计算。

删除正在读的书后仍停留在书库，可另选一本，关闭书库回到欢迎页。删除最后一本后仍可导入 PDF。如果提示清理尚未完成，稍后再打开书库会重试。详见[整理书库和删除走查](docs/superpowers/plans/2026-12-20-library-management.md#真机走查未执行)。

换书失败会留在原书。看到「副本不可用」可重新导入原 PDF。点书或重新导入时，若阅读记录无法恢复或页码超出范围，可取消或选「只读打开」，保留原有记录。书库存放在这台 iPad 上，删除 App 可能丢失书籍和笔记。详见[书库设计](docs/superpowers/specs/2026-12-20-pdf-library-design.md)和[验证计划](docs/superpowers/plans/2026-12-20-pdf-library.md)。

## PDF 章节管理

点阅读页左上角的书本菜单，选择「管理章节」。点一章可以改名、改起始页、拆分，或与相邻章节合并。页码按 PDF 从第 1 页算起。例子中原章跨第 25–63 页，想让第 49 页另起一章，就在「拆分」中输入新章名和 49。

点「预览」回到整本目录，核对第 25–48 页和第 49–63 页的卡片数。可接着调整、撤销上一步或恢复自动目录。点「保存」才会生效，点「取消」放弃本轮修改。调整只存本机，原 PDF、卡片、问答与手写都保留。缺少书签时也能从整本书手动拆章。

首版支持以整页调整一级目录。已有修订损坏时会提示并回到自动分章，保留原存档，暂停编辑该书目录。详见[交互设计](docs/superpowers/specs/2026-12-20-pdf-chapter-management-design.md)和[验证计划](docs/superpowers/plans/2026-12-20-pdf-chapter-management.md)。

## 本地运行

需要 Xcode、XcodeGen 和已配对的 iPad 真机。原型采用 Swift 6，最低部署目标为 iPadOS 18。应用仅使用系统框架。工程由 [project.yml](ios/project.yml) 生成，新增或移除源文件后重新生成。

```sh
xcodegen generate --spec ios/project.yml
open ios/VibeReading.xcodeproj
```

调试时可在启动参数中添加 `-vr-fixture fresh`，用隔离目录新建三章五页的样例与一张高亮卡。追加 `-vr-library` 可测试两本书来回切换，追加 `-vr-empty-library` 可测试空书库。若需检查长列表在横竖屏切换后能否找回原卡，追加 `-vr-prior-highlights`。改用 `-vr-fixture resume` 可续读上次的隔离样例。移除参数即可回到普通书库。调试样例不会进入 Release。

真机调试使用 [Debug.xcconfig](ios/Debug.xcconfig) 自动签名。选用自己的开发团队时，在本机的 `ios/Signing.local.xcconfig` 写入 `DEVELOPMENT_TEAM[sdk=iphoneos*] = 你的团队标识`。这个文件由 Git 忽略，重新生成工程后仍然生效。模拟器和 Release 不依赖该团队配置。

在 Xcode 选择已配对、已开启开发者模式的 iPad，解锁后运行 `VibeReading`。首次启动若提示开发者未受信任，请在 iPad 的「设置 → 通用 → VPN 与设备管理」核对自己的开发账号和应用名称后再确认。开发签名过期后使用同一团队与应用标识重新构建安装，保留原应用和数据。

分章和书库逻辑可在 Mac 独立测试。该[测试包](ios/Package.swift)直接编译应用的目录、存档和笔迹队列代码，用自制 PDF 验证分章、首页封面、布局计算、置顶与排序、书名搜索、分组、进度、换书、重命名、整书删除及故障恢复。运行后分别核对两组 XCTest 结果。实际布局、笔尖手感、手掌误触和画布回调时序需在真机验收。

```sh
swift test --package-path ios --disable-swift-testing
```

应用会话、界面和书写仍只用 iPad 真机测试。将 Xcode 中该 iPad 的标识符（UDID）设为本地环境变量 `VR_IPAD_UDID`，然后从仓库根目录运行全套测试。设备不可用时保留未验证项，不切换到模拟器。

```sh
xcodegen generate --spec ios/project.yml
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading \
  -destination "platform=iOS,id=${VR_IPAD_UDID:?请先指定真机 UDID}" \
  -derivedDataPath "$PWD/ios/.build/DerivedData" -jobs 2 \
  -parallel-testing-enabled NO -collect-test-diagnostics never test
```

无签名设备构建只验证编译和打包。真机运行需要已授权的签名配置和兼容的笔，按[走查单](docs/superpowers/plans/2026-12-15-ipad-reader-field-check.md)分别记录。

```sh
xcodebuild -project ios/VibeReading.xcodeproj -scheme VibeReading \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$PWD/ios/.build/ReleaseCheck" -jobs 2 CODE_SIGNING_ALLOWED=NO build
```

## 从这里开始

- [项目状态与下一步](PROJECT_STATUS.md)：唯一的日常进度与交接入口。
- [现行产品规格 v0.3](docs/product/mvp-v0.3.md)：功能、状态、来源与验收约束。
- [现行设计稿](docs/design/2026-11-10/revision-v0.3/README.md)：统一卡片、展开聊天、左脑图右写字板。
- [会话图片与文件索引](docs/conversation-assets.md)：历次产物与当前可用路径。
- [MarginNote 拆解](docs/research/marginnote-product-teardown.md)：参考依据。

## 协作方式

使用 Superpowers 按「明确问题与设计 → 制定实施计划 → 实现与测试 → 审查与验证」推进。工作规则见 [AGENTS.md](AGENTS.md)，Claude Code 从 [CLAUDE.md](CLAUDE.md) 进入同一套规则。

不重复创建另一套产品规格或进度看板。未来经确认的新设计放在 `docs/superpowers/specs/`，可执行计划放在 `docs/superpowers/plans/`；尚未确定技术方案的里程碑不冒充实施计划。
