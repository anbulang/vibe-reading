# MarginNote 参考设计 · 第三轮

日期：2026-11-09（Asia/Shanghai）

用户要求：参考 MarginNote，使用生图能力生成阅读 App 设计稿。

本轮独立生成三张横屏主界面设计稿，编号对应当前轮图像结果在对话中的实际展示顺序：

- [设计稿 1](option-01.png)：左侧正文、右侧章节标记与解释。
- [设计稿 2](option-02.png)：左侧标记索引、右侧正文与段内解释。
- [设计稿 3](option-03.png)：完整宽度正文、底部摘录与解释栏。

## 实际参考

已读取 [MarginNote 官方卡片机制页面](https://www.marginnote.com/en/features/card-axis/index.html)，下载并查看官方实际界面截图。三次生图均实际附加 [原文、卡片和脑图的官方截图](references/real_card_pivot_3view.png)，对应 [官方原图地址](https://www.marginnote.com/assets/screenshots/real_card_pivot_3view.png)。

另查看了 [官网脑图素材](references/hero_doc_mindmap_split.png)，对应 [官方原图地址](https://www.marginnote.com/assets/screenshots/hero_doc_mindmap_split.png)。其实际可见内容主要是脑图，未把它附加到本轮生成请求中。

借鉴范围：白色正文与浅灰工作区、紧凑工具栏、摘录与原文高亮的颜色对应、保留来源的摘录对象、正文和标记并列呈现。
新设计省去脑图、复杂画布、复习考试与密集工具栏。标记清单承接 MVP 的整理工作，思维导图仍为后续范围。

## 生成与产品边界

- 使用内置图像生成工具。用户指定 GPT-image-6，但当前接口没有模型选择或型号核验能力；已在生成前说明，不能确认实际模型型号。
- 三次调用均使用真实本地参考图路径，透明背景关闭。
- 提示词目标尺寸 1440 × 1024；实际生成文件均为 1487 × 1058，未做后期图像编辑。
- 均显示完整章节的最后一页：选段解释、独立标记操作、本章标记、原文定位和章末“我来讲讲”入口。
- 示例正文为原创占位内容，代表最后一屏，不代表整章长度。
- 横屏只是视觉探索，尚未确定最终平台。
- 这是静态设计稿，未实现或验证交互。用户在本轮展示后回复“1”，已选择设计稿 1 作为后续视觉基准；尚未构建代码。

后续流程细化见 [已选方向与状态规格](../selected-direction.md)。

[完整提示词](prompts.md)

原始生成文件保留：

- 设计稿 1：`/Users/chaucer/.codex/generated_images/01a1b6ba-d2b9-7723-8f1c-171df4c6c95b/exec-42f2f567-9033-412e-b6cb-696381aef148.png`
- 设计稿 2：`/Users/chaucer/.codex/generated_images/01a1b6ba-d2b9-7723-8f1c-171df4c6c95b/exec-6e5b8068-c84a-4933-a902-629480c10c7c.png`
- 设计稿 3：`/Users/chaucer/.codex/generated_images/01a1b6ba-d2b9-7723-8f1c-171df4c6c95b/exec-f26b8966-9732-4204-9c85-b25e5d346eb9.png`

