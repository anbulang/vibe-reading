# Vibe Reading

面向新手的 AI 阅读 App：阅读完整章节，通过标记、选段解释和手写形成理解，再到独立的「输出」空间用自己的话讲清楚。

首发平台为 **iPad**，优先验证手写笔体验。[第一阶段原型](ios/project.yml)已可运行。开发路线和验收条件见 [7 条 GitHub Issue](https://github.com/anbulang/vibe-reading/issues)。真机自动化、实笔及新手观察的进度分别记录在[项目状态](PROJECT_STATUS.md)。

## 第一阶段 · iPad 阅读原型

[标黄与极光紫对比](docs/design/2026-12-16/ipad-reader-p1/aurora.png) · [选文菜单](docs/design/2026-12-16/ipad-reader-p1/selection.png) · [早期静态稿](docs/design/2026-12-15/ipad-reader-p1/README.md) · [Apple Pencil 操作图](docs/design/2026-12-15/ipad-reader-p1/Vibe-Reading-Apple-Pencil-Guide.pdf) · [技术选型](docs/superpowers/specs/2026-12-15-ipad-reader-prototype-design.md) · [开发计划](docs/superpowers/plans/2026-12-15-ipad-reader-prototype.md) · [真机走查](docs/superpowers/plans/2026-12-15-ipad-reader-field-check.md)

从「文件」打开一份可复制文字的本地 PDF。标题菜单可切换章节和文件。能识别的一级书签用作分章依据，缺少有效书签时保留整本连续阅读。

- **选文**　用笔点词或拖选，也可用手指长按。拖选时首尾默认选整词，松开即标黄，首次保存后会提示「已存入本章卡片」。侧栏保持原样，两端拖柄可精调到字符。
- **对话**　点「解释」或「继续对话」在原卡查看本地模拟解释，草稿和历史留在卡内。上翻查看历史时可点「有新回复」回到底部，自己发送也会接着看最新消息。
- **极光紫**　拿到解释后，默认高亮变为浅紫渐变，旁边有紫色星光。自己选过的颜色保留。紫色只表示有解释可回看，理解程度由读者自己判断。
- **双向定位**　在「选文」模式轻点已有高亮，侧栏会展开并滚到对应卡片。列表滚远后，再点同一处就能找回。直接点卡片，书页定位到原文，两侧用描边突出当前选择。窄屏下卡片浮窗会避开点选的文字，点卡片回到原文时浮窗收起。要进入对话，点「解释」或「继续对话」。
- **修改**　点卡片或对话右上角的「⋯」，可编辑标题和自己的备注、换色或调整选段。也可直接点书页上的旧高亮再拖动端点。精调后沿用原卡，旧问答保留当时的引文。
- **移除与撤销**　纯标记可在色板里「取消标记」。有备注、对话或附件时，选「仅去掉高亮」保留卡片。长按已有高亮或打开卡片「⋯」，点「删除标记」或「删除整卡」会同时移除高亮与对应卡片，10 秒内可撤销。附件可单独移除，纯手写卡须保留一份作为来源。整卡删除不影响原页墨迹。
- **书写**　用笔书写，用手指滚动和缩放。首次保存笔迹会提示「已保存到原页」。再次点击画笔可换笔种。撤销和重做作用于当前页的本次书写。
- **复制手写**　用套索圈住完整笔画，圈空可直接重圈。预览显示笔数。从卡片回原文后，在同章可按页码和摘录一键追加副本，也能换一张或新建。替换指定附件前可对比新旧笔迹。擦掉原迹不会删除副本。
- **保存**　原文件不变，应用内副本、页笔迹、卡片及阅读位置存于本机。看到「未保存，重试」请先重试，确认成功后再换书。若提示磁盘上已有其他版本，当前会话会停止写入冲突文件，请先另行保留未保存的修改，再重启阅读器。遇到损坏的卡片或手写附件时保留原记录，以只读方式打开。删除 App 可能丢失本地记录。

前一版已在 iPad 真机验证贴掌书写、单指滚动、双指缩放、跨页截笔和[缩放前后的笔迹对齐](docs/research/2026-12-20-ipad-ink-drift.md)。当前版本包含[保存与选区修正](docs/superpowers/plans/2026-12-20-ipad-reader-pr-review.md)和[三组阅读反馈改进](docs/superpowers/plans/2026-12-21-reader-feedback.md)，真机进度见[项目状态](PROJECT_STATUS.md#验证与限制)。停笔或轻加压后滑向按钮、压感、倾斜、笔身双击，以及抬笔后立即滚动、切换布局或退到后台时的末笔恢复，仍需兼容设备实测。真实 AI、EPUB、网页导入、脑图和「输出」列在后续阶段。

## 本地运行

需要 Xcode、XcodeGen 和已配对的 iPad 真机。原型采用 Swift 6，最低部署目标为 iPadOS 18。应用仅使用系统框架。工程由 [project.yml](ios/project.yml) 生成，新增或移除源文件后重新生成。

```sh
xcodegen generate --spec ios/project.yml
open ios/VibeReading.xcodeproj
```

默认进入本地书库。调试时可在启动参数中添加 `-vr-fixture fresh`，用隔离目录新建三章五页的样例与一张高亮卡。改为 `-vr-fixture resume` 可重开同一份样例。在 `fresh` 后追加 `-vr-prior-highlights` 可检查长列表定位，追加 `-vr-loop` 可在点套索时预览两笔合成手写，追加 `-vr-chat-history` 可在长对话顶部点「回复」模拟迟到的消息。移除参数即可回到普通书库。调试样例不会进入 Release。

真机调试使用 [Debug.xcconfig](ios/Debug.xcconfig) 自动签名。选用自己的开发团队时，在本机的 `ios/Signing.local.xcconfig` 写入 `DEVELOPMENT_TEAM[sdk=iphoneos*] = 你的团队标识`。这个文件由 Git 忽略，重新生成工程后仍然生效。模拟器和 Release 不依赖该团队配置。

在 Xcode 选择已配对、已开启开发者模式的 iPad，解锁后运行 `VibeReading`。首次启动若提示开发者未受信任，请在 iPad 的「设置 → 通用 → VPN 与设备管理」核对自己的开发账号和应用名称后再确认。开发签名过期后使用同一团队与应用标识重新构建安装，保留原应用和数据。

本项目只用 iPad 真机测试。将 Xcode 中该 iPad 的标识符（UDID）设为本地环境变量 `VR_IPAD_UDID`，然后从仓库根目录运行全套测试。设备不可用时保留未验证项，不切换到模拟器。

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
