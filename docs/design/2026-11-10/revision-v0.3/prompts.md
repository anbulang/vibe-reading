# v0.3 完整生成提示词

三个独立内置生图请求，透明背景关闭。未使用不可用的模型选择参数。

## 统一卡片与阅读笔工具

实际图像参考：v0.2 阅读聊天稿与 MarginNote 三视图截图。

```text
Use case: ui-mockup. One coherent, production-quality Chinese app screenshot, never a collage or presentation board. Continue Vibe Reading's existing design language: white reading paper, pale cool-gray workspace, cobalt-blue controls, fine separators, strong Chinese serif book typography and clear sans-serif UI. Match landscape proportions of the source, target 1487 x 1058. Flat edge-to-edge app UI, no tablet bezel, stylus object, hands, browser chrome, clock or outside scene.
Current user corrections supersede old screenshots:
- Rename every current "练习册" navigation label to "输出". Use the exact global navigation "书库", "阅读", "输出".
- Keep ALL excerpt/mark cards and understanding cards together in ONE card collection, mixed by source order in reading and by topic in the map. Do not split types into separate tabs or feeds.
- Conversation is the EXPANDED STATE OF ONE CARD. Clicking 解释 creates/opens that card in a dedicated focused chat window/pane. Messages are not mixed among ordinary cards. The card collapses back into the same ordinary card block with its history retained. No unrelated global chatbot.
- Reading has no full-width bottom completion or practice bar. No "本章已读完", no "我来讲讲", no forced output action in reading.
- The OUTPUT destination presents the chapter card mindmap/outline as the main LEFT structure, and a LARGE handwriting board on the RIGHT. Default about 45% / 55%, with a visible draggable split handle, giving writing more room. Reading and output are separate destinations.
- Reading supports pen highlighting, PEN TAP-SELECTION FOR EXPLANATION, and arbitrary freehand writing over or beside the document. Offer explicit compact pen modes "书写", "标记", "解释" and multiple ink colors. This is not pen-only-for-writing. Preserve annotations visually independent of printed text.
- Chapter detection is automatic; keep "目录" and plausible "第三章 / 共 12 章" navigation. Source is a complete chapter; only the current page is visible.
- AI organizes all saved chapter cards, with optional source-grounded additions, quietly indicates status at the right edge, then stores the structure in 输出. AI-added nodes are visibly labeled, never disguised as personal marks.
The user specifically rejected an overly simple INDENTED TREE LIST. For a map view use a REAL TWO-DIMENSIONAL MARGINNOTE-INSPIRED CARD MINDMAP: central topic, branching connectors, colored groups, nested content cards, fold controls, legible snippets, source locators, handwritten notes, one meaningful cross-branch relation, zoom/pan/fit affordances. Do not just render rows with circles and indentation. Preserve simple top-level controls for beginners.
Actual MarginNote imagery attached is visual inspiration ONLY for card headers, expanded-card behavior, group frames, branch routing and rich content nodes. Never reproduce its medical/anatomy/biochemistry content or app branding.
Common original sample book: "学习的方式", "第三章", chapter "理解与记忆".
Reading paragraphs:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
Use clear simplified Chinese, UI mostly 16–18px reference-scale, reading prose 24–26px, generous line-height. Actual map-card snippets can be 15–17px but never tiny blurry text. No more than 2 type families aside from authentic hand-drawn ink.
No scores, exam pass badges, streaks, timers, promotional banners, generic dashboard cards, generated complete answers, unnecessary forms, or model pickers. Current date 2026-11-10 Asia/Shanghai; dates need not appear.

SCREEN NAME: Unified Chapter Cards and Pen Reading.
Reference image 1 is our current app styling. Replace its existing chat pane with the UNIFIED CARD COLLECTION, and rename the navigation to 输出. Reference image 2 is an actual MarginNote expanded-card screenshot; borrow the clear card identity, colored header strips, source text body, small corner chevrons and restrained depth. Do not copy its large modal or anatomy images.
Layout: top app toolbar about 64px, reading selected. Broad white document ~940px wide, right card pane ~495px, optional thin far-right AI rail. Reading reaches the bottom with no completion bar.
Reading header: "目录", "第三章 / 共 12 章", large title "理解与记忆". Five book paragraphs, comfortable margins. Yellow pen highlighting on first paragraph and pale rose on the second. A red hand-drawn circle around the small word "联系" in the third paragraph, and a blue handwritten note in the margin "背下来 ≠ 真理解", clearly separate from printed prose.
Near the top of the document, a compact floating PEN TOOL STRIP that does not cover prose: three clear modes with icon and label "书写", "标记", "解释"; 书写 selected. To its right small black, blue, red, green, yellow color swatches; blue active. Include a small eraser and undo icon, no oversized toolbar. This must convey that the same pen can mark, select to explain, and freely write in colors.
Right pane title "本章卡片 · 8". Small view toggle "卡片 | 脑图", 卡片 active. These are views of the SAME collection, not separate card types. Under it a quiet "按原文顺序".
Show three content-rich but compact card blocks with consistent shape, each ~170–200px high, separated by 16px:
A yellow-header excerpt card titled "熟悉不等于理解". Body quote "熟悉一个概念，并不意味着我们能够解释它。" A small handwritten-blue personal note "试着举自己的例子". Footer small type label "标记", source "第 1 段 ↗".
A blue-header UNDERSTANDING card titled "背下来就算理解了吗？". Body a short source quote "理解不仅是记住结论，更是说清结论之间的联系。" Then clearly labeled "AI 摘要：还需要解释观点之间的联系。" Footer "理解 · 4 条对话", source "第 3 段 ↗", small corner expand chevron. It is an ordinary card block, NOT an open chat window. No chat bubbles or message composer anywhere in this screenshot.
A pale-pink excerpt card titled "讲不清时回原文". Body quote "如果讲述停在某个地方，可以回到原文寻找依据。" Footer "标记", source "第 4 段 ↗". Same body style as the other cards.
Cards share one list and are mixed naturally. No separate section called 理解卡片. Small AI spark status icon at the far right, not a global conversation tab. Leave enough whitespace that card identity and source linkage feel precise and approachable.
```

## 理解卡片展开为聊天

实际图像参考：本轮统一卡片生成结果。

```text
Use case: ui-mockup. One coherent, production-quality Chinese app screenshot, never a collage or presentation board. Continue Vibe Reading's existing design language: white reading paper, pale cool-gray workspace, cobalt-blue controls, fine separators, strong Chinese serif book typography and clear sans-serif UI. Match landscape proportions of the source, target 1487 x 1058. Flat edge-to-edge app UI, no tablet bezel, stylus object, hands, browser chrome, clock or outside scene.
Current user corrections supersede old screenshots:
- Rename every current "练习册" navigation label to "输出". Use the exact global navigation "书库", "阅读", "输出".
- Keep ALL excerpt/mark cards and understanding cards together in ONE card collection, mixed by source order in reading and by topic in the map. Do not split types into separate tabs or feeds.
- Conversation is the EXPANDED STATE OF ONE CARD. Clicking 解释 creates/opens that card in a dedicated focused chat window/pane. Messages are not mixed among ordinary cards. The card collapses back into the same ordinary card block with its history retained. No unrelated global chatbot.
- Reading has no full-width bottom completion or practice bar. No "本章已读完", no "我来讲讲", no forced output action in reading.
- The OUTPUT destination presents the chapter card mindmap/outline as the main LEFT structure, and a LARGE handwriting board on the RIGHT. Default about 45% / 55%, with a visible draggable split handle, giving writing more room. Reading and output are separate destinations.
- Reading supports pen highlighting, PEN TAP-SELECTION FOR EXPLANATION, and arbitrary freehand writing over or beside the document. Offer explicit compact pen modes "书写", "标记", "解释" and multiple ink colors. This is not pen-only-for-writing. Preserve annotations visually independent of printed text.
- Chapter detection is automatic; keep "目录" and plausible "第三章 / 共 12 章" navigation. Source is a complete chapter; only the current page is visible.
- AI organizes all saved chapter cards, with optional source-grounded additions, quietly indicates status at the right edge, then stores the structure in 输出. AI-added nodes are visibly labeled, never disguised as personal marks.
The user specifically rejected an overly simple INDENTED TREE LIST. For a map view use a REAL TWO-DIMENSIONAL MARGINNOTE-INSPIRED CARD MINDMAP: central topic, branching connectors, colored groups, nested content cards, fold controls, legible snippets, source locators, handwritten notes, one meaningful cross-branch relation, zoom/pan/fit affordances. Do not just render rows with circles and indentation. Preserve simple top-level controls for beginners.
Actual MarginNote imagery attached is visual inspiration ONLY for card headers, expanded-card behavior, group frames, branch routing and rich content nodes. Never reproduce its medical/anatomy/biochemistry content or app branding.
Common original sample book: "学习的方式", "第三章", chapter "理解与记忆".
Reading paragraphs:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
Use clear simplified Chinese, UI mostly 16–18px reference-scale, reading prose 24–26px, generous line-height. Actual map-card snippets can be 15–17px but never tiny blurry text. No more than 2 type families aside from authentic hand-drawn ink.
No scores, exam pass badges, streaks, timers, promotional banners, generic dashboard cards, generated complete answers, unnecessary forms, or model pickers. Current date 2026-11-10 Asia/Shanghai; dates need not appear.

SCREEN NAME: The Same Understanding Card Expanded.
The attached image is the new unified card view. Create its exact next interaction state. Preserve ALL main geometry, top navigation, left reading text, handwritten blue margin note, red circle, saved highlights and typography. "阅读" remains selected; output navigation is exactly "输出".
The user has tapped the middle BLUE understanding card titled "背下来就算理解了吗？". It expands to a focused conversation in the SAME right-side region, replacing the entire ordinary card list. There must be NO other excerpt cards visible beside or below the open conversation, and no chat messages inserted into a list. It is NOT a new global AI chat destination.
At the top of this right panel use the SAME light-blue card header strip and the SAME title "背下来就算理解了吗？". A small type marker "理解卡片" identifies it. At the right of the header a clear collapse arrow with label "收起卡片", not a delete icon. Preserve its visual card identity as it becomes tall.
Under the header, pin the originating quote in a restrained source block:
"理解不仅是记住结论，更是说清结论之间的联系。"
Source line "第三章 · 第 3 段" and blue "回到原文".
Then exactly FOUR compact chat messages with natural spacing, clear user vs AI alignment, calm flat surfaces:
User pale blue bubble right: "这句话怎么理解？"
AI left: "记住结论，是知道“是什么”；理解还要说清“为什么”，以及观点之间如何相连。"
User right: "那背下来，就算理解了吗？"
AI left: "还不能这样判断。试着换一种说法，再举一个自己的例子，看看是否能说明这些联系。"
Small source-link label below the last AI response: "依据本章原文 ↗".
Only at the bottom of THIS EXPANDED CARD, show a quiet line "对话保留在这张卡片中" and message composer "继续追问…" with a blue send arrow. The composer must not span the document or become an app footer.
Pen toolbar in reading stays visible with "解释" selected instead of "书写", and the selected source sentence softly blue. Pen color dots, eraser and undo remain compact. This state demonstrates pen-point explanation. No fake physical stylus or pointer arrow.
The app's top navigation remains 阅读, no global chat tab, no separate chat sidebar. No completion strip or practice CTA in the reader. Closing is understood as returning this SAME card to the unified list, not deleting its dialogue or marking it mastered.
```

## 左脑图右大写字板的输出工作区

实际图像参考：本轮统一卡片生成结果与 MarginNote 实际脑图截图。

```text
Use case: ui-mockup. One coherent, production-quality Chinese app screenshot, never a collage or presentation board. Continue Vibe Reading's existing design language: white reading paper, pale cool-gray workspace, cobalt-blue controls, fine separators, strong Chinese serif book typography and clear sans-serif UI. Match landscape proportions of the source, target 1487 x 1058. Flat edge-to-edge app UI, no tablet bezel, stylus object, hands, browser chrome, clock or outside scene.
Current user corrections supersede old screenshots:
- Rename every current "练习册" navigation label to "输出". Use the exact global navigation "书库", "阅读", "输出".
- Keep ALL excerpt/mark cards and understanding cards together in ONE card collection, mixed by source order in reading and by topic in the map. Do not split types into separate tabs or feeds.
- Conversation is the EXPANDED STATE OF ONE CARD. Clicking 解释 creates/opens that card in a dedicated focused chat window/pane. Messages are not mixed among ordinary cards. The card collapses back into the same ordinary card block with its history retained. No unrelated global chatbot.
- Reading has no full-width bottom completion or practice bar. No "本章已读完", no "我来讲讲", no forced output action in reading.
- The OUTPUT destination presents the chapter card mindmap/outline as the main LEFT structure, and a LARGE handwriting board on the RIGHT. Default about 45% / 55%, with a visible draggable split handle, giving writing more room. Reading and output are separate destinations.
- Reading supports pen highlighting, PEN TAP-SELECTION FOR EXPLANATION, and arbitrary freehand writing over or beside the document. Offer explicit compact pen modes "书写", "标记", "解释" and multiple ink colors. This is not pen-only-for-writing. Preserve annotations visually independent of printed text.
- Chapter detection is automatic; keep "目录" and plausible "第三章 / 共 12 章" navigation. Source is a complete chapter; only the current page is visible.
- AI organizes all saved chapter cards, with optional source-grounded additions, quietly indicates status at the right edge, then stores the structure in 输出. AI-added nodes are visibly labeled, never disguised as personal marks.
The user specifically rejected an overly simple INDENTED TREE LIST. For a map view use a REAL TWO-DIMENSIONAL MARGINNOTE-INSPIRED CARD MINDMAP: central topic, branching connectors, colored groups, nested content cards, fold controls, legible snippets, source locators, handwritten notes, one meaningful cross-branch relation, zoom/pan/fit affordances. Do not just render rows with circles and indentation. Preserve simple top-level controls for beginners.
Actual MarginNote imagery attached is visual inspiration ONLY for card headers, expanded-card behavior, group frames, branch routing and rich content nodes. Never reproduce its medical/anatomy/biochemistry content or app branding.
Common original sample book: "学习的方式", "第三章", chapter "理解与记忆".
Reading paragraphs:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
Use clear simplified Chinese, UI mostly 16–18px reference-scale, reading prose 24–26px, generous line-height. Actual map-card snippets can be 15–17px but never tiny blurry text. No more than 2 type families aside from authentic hand-drawn ink.
No scores, exam pass badges, streaks, timers, promotional banners, generic dashboard cards, generated complete answers, unnecessary forms, or model pickers. Current date 2026-11-10 Asia/Shanghai; dates need not appear.

SCREEN NAME: Card Mindmap on the Left, Large Writing Board on the Right.
Image 1 is our current new reading app: use its visual identity, exact navigation "书库 / 阅读 / 输出" and pen palette style. Image 2 is the ACTUAL MARGINNOTE CARD MINDMAP: study its rich excerpt cards, colored header bands, grouping frames, curved tree connections, fold controls and mixed note content. The user's key criticism was that our old map was merely an indented list; THIS OUTPUT MUST SHOW A REAL SPATIAL CARD MINDMAP.
We are in the SEPARATE "输出" destination, visibly selected in blue. No original book page or chat pane here.
Main layout under the 64px app toolbar: LEFT pane approximately 45% (~670px) is the chapter card-map workspace; RIGHT pane approximately 55% (~817px) is a genuinely large writing board. A thin draggable divider with small grip separates them. Do not swap sides. The right handwriting board must be visibly larger than the left map.
LEFT PANE:
Header "第三章 · 理解与记忆", compact view switch "脑图 | 大纲", 脑图 active. Small expand/maximize button at far right of this header, for opening the map alone. Below header the actual graph canvas has a pale gray-lilac base like MarginNote, spacious but not empty.
At the top-center of this graph, root node "理解与记忆". Route smooth colored connectors to THREE spatial group containers, not to rows in a list:
- Upper-left yellow-tinted frame "概念边界", containing one rich yellow excerpt card "熟悉不等于理解" with two-line quoted content "熟悉一个概念，并不意味着我们能够解释它。", source footer "第 1 段 ↗"; and a compact BLUE understanding card "背下来算理解吗？" with "AI 摘要：还要解释观点间的联系。" plus a tiny dialogue icon and "4 条对话".
- Upper-right blue-tinted frame "联系与例子", containing a card "解释为什么成立" with excerpt "不仅要说出结论，还要说明它为什么成立。" source "第 2 段 ↗"; and a card "用例子检查理解" with a small authentic handwritten blue note "换一个自己的例子", source "第 3 段 ↗".
- Lower-center green-tinted frame "回查与修订", containing two short content cards connected as siblings: "讲不清时回原文" with excerpt "回到原文寻找依据。", source "第 4 段 ↗"; and "保留未解问题" with teal "AI 补充" badge, short content "把不清楚的问题标记下来。", source "第 4 段 ↗".
Add a small collapsed supplementary node "适用情境" tagged "AI 补充" attached near 概念边界; it can be a compact title card. Tiny plus/minus fold circles are visible at one branch connection.
Cards have varied natural heights, white bodies, colored top bands, 6px corners, subtle outlines and minimal shadows. Mark and understanding cards are mixed within TOPIC groups, not grouped by type. Each contains readable content, not only a title. This is the same set of cards as the reader, represented spatially.
At least one dotted curved cross-branch relation from 用例子检查理解 toward 回查与修订, clearly labeled "发现问题后回查" with tiny "AI 建议" below. Keep it routed around cards without crossings through text.
Fit the main groups in the left pane with sensible 15–17px card typography; do not flatten it into three vertically stacked lists. Use two columns of groups and a lower group, creating a real spatial structure. Bottom-left small canvas controls "- 85% +", "适应画布", no giant toolbar. Some nodes may be collapsed rather than shrinking text.
RIGHT PANE:
Header "写字板", small subtitle "用自己的话讲清这一章"; upper-right modest blue primary "查看反馈" and small "草稿已保存". This action belongs only to 输出.
Below header a compact tool strip: pen, highlighter, eraser, undo; black, blue, red, green, yellow color swatches. Blue pen selected. Optional simple "手写 | 键盘" switch, 手写 active.
A very large plain white writing surface with extremely faint ruled lines spans nearly the entire right pane down to the bottom. Leave substantial empty writing space below the user's notes.
Authentic hand-drawn pen notes, not typed serif text:
In BLUE, "熟悉 ≠ 理解" with a soft yellow marker underline.
In BLACK, two lines "理解要说清：是什么、为什么，" and "以及观点之间怎样联系。"
In RED, smaller margin note "不能只重复结论".
In GREEN, "讲述 → 发现卡点 → 回原文 → 再解释".
A small blue hand-drawn arrow links the first line to the black explanation.
At bottom inside the board, quiet "查看识别文字" link. Raw multicolor ink remains visible, never replaced by OCR text.
No chat messages, no practice sidebar on the left, no tiny writing widget. The first impression should be a useful pen-enabled output workspace: substantial MarginNote-like knowledge cards and relationships to the LEFT, a larger clean writing page to the RIGHT.
```

