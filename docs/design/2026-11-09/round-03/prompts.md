# 第三轮完整生成提示词

三次独立请求，均实际附加 `references/real_card_pivot_3view.png`，设置 `transparent_background: false`。没有指定不可用的模型参数。

## 设计稿 1

```text
Use case: ui-mockup. Create realistic, production-quality UI with clear hierarchy, strong typography, intentional spacing. One single focused primary screen, not a feature inventory, collage, presentation board, or multiple screens.
Product: Vibe Reading, a simplified Chinese AI-assisted reading app for beginners. The user explicitly asks to reference MarginNote's actual interface. The attached official MarginNote screenshot is the visual grounding. Study its white document against a very pale neutral workspace, compact native toolbar, understated blue controls, pastel excerpt color matching, source-linked excerpt objects, and simultaneous reading/notes layout. Preserve this recognizable scholarly document-workspace language, but drastically simplify the tool density for a newcomer. Redesign for the user's own product, not a branded MarginNote clone.
Target: 1440 x 1024 landscape app viewport, flat edge-to-edge UI, natural proportions. No device frame, perspective, browser chrome, surrounding presentation canvas, OS status bar or clock. Landscape is a visual assumption, not a final platform decision.
Hierarchy: book prose occupies most of the view. One primary CTA at chapter completion, "我来讲讲". Organize with whitespace, alignment, typography and hairline dividers; subtle surface tints before borders; very restrained shadows only for the small selection popover. Actual saved excerpts may be standalone small cards like MarginNote, but no nested card grids or dashboard metrics.
Typography: 14–16px clear sans-serif UI, 20–22px Chinese serif reading text, 1.7 line-height, about 28–38 Chinese glyphs per line, title around 28–30px. Maximum two font families. Simplified Chinese must be legible and correctly written.
Hard product constraints: the minimum reading and output unit is an ENTIRE CHAPTER, which can be read over multiple sessions. The screenshot is the last screenful of a full chapter, not a short reading challenge. Selected-passage explanation and persistent marking are separate capabilities. A chapter marks list retains direct links back to original passages and optional reader notes. After completing the chapter, "我来讲讲" invites the user's own explanation of the whole chapter. No automatic answer-writing. Mindmaps are future scope: OMIT all mindmaps, node canvases, graph lines, mindmap buttons, or disabled mindmap placeholders in the new design. Also omit tests, scores, streaks, timers, advanced tool palettes, import dialogs, dashboards, AI model selectors and chatbots.
Exact common app labels: "Vibe Reading", "书库", book "学习的方式", "第三章", chapter title "理解与记忆", small "本章最后一页", "本章标记 · 6". Small selection popover contains two separate labeled actions: "解释一下" and "标记". Use subtle blue temporary selection for the selected sentence, distinct from pale yellow or pink previously saved highlights. Marks must visibly relate to their source via identical quoted text and color, not decorative connector lines.
Book body, an original sample of the final page, not the whole chapter:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
Selected sentence exactly: "理解不仅是记住结论，更是说清结论之间的联系。"
AI explanation is a small, clearly distinct supporting block:
title "解释一下"
text "记住结论，是知道“是什么”；理解结论，还要说清“为什么”，以及不同观点如何相连。"
small source label "依据本章原文", link "回到原文", close control.
Saved excerpt samples, user-created marks, NOT AI summaries:
yellow: "熟悉一个概念，并不意味着我们能够解释它。" source "本页 · 第 1 段"; optional note "我的想法：试着举一个自己的例子。"
pink: "解释需要把零散的知识重新组织起来。" source "本页 · 第 2 段".
Footer: "本章已读完"; primary "我来讲讲"; optional quiet "下一章". No midchapter percentage and no progress contradiction.
Reference source: https://www.marginnote.com/en/features/card-axis/index.html ; attached official asset https://www.marginnote.com/assets/screenshots/real_card_pivot_3view.png . Borrow visual organization only; do not reproduce its anatomy diagrams, medical text, modal, flashcards or mindmap.
Current date: 2026-11-09 Asia/Shanghai. No date or time-sensitive copy needs to appear.
DIRECTION NAME: Chapter Desk.
Strongly evoke MarginNote's practical split workspace, stripped down to reading and source-linked excerpts.
Layout: top native-style light gray toolbar 58px, book navigation left, chapter name center, minimal typography/search controls right. Beneath it, a broad left document area about 1000px wide and right study margin about 380px wide, separated by a single hairline and understated resize grip. No global navigation sidebar.
The left document is warm white with 65px side padding, compact chapter title, five paragraphs and the small selected-text action popover. A softly colored saved highlight in paragraph one exactly matches the first excerpt on the right.
Right pane has a light cool-gray base #F3F4F7, header "本章标记 · 6" and a small collapse icon. Show the two saved excerpt cards stacked vertically with thin pastel header stripes, restrained 6px corner radius and flat white bodies; clear source links and optional personal note.
Below those cards, use a plain blue-accented "解释一下" block for the currently selected sentence. This explanation block is not a third saved mark: visually separate with a hairline and clearly label it. Include source link and close control. Leave generous blank breathing room beneath, no additional tools.
Full-width slim footer at bottom of workspace shows chapter completion and a blue filled "我来讲讲" button at far right. Use sober blue #356BD3, neutral gray chrome and high-quality native desktop/tablet UI proportions. The result should look like a focused, modern MarginNote-inspired reader, not a generic AI chat app or ebook marketing site.
```

## 设计稿 2

```text
Use case: ui-mockup. Create realistic, production-quality UI with clear hierarchy, strong typography, intentional spacing. One single focused primary screen, not a feature inventory, collage, presentation board, or multiple screens.
Product: Vibe Reading, a simplified Chinese AI-assisted reading app for beginners. The user explicitly asks to reference MarginNote's actual interface. The attached official MarginNote screenshot is the visual grounding. Study its white document against a very pale neutral workspace, compact native toolbar, understated blue controls, pastel excerpt color matching, source-linked excerpt objects, and simultaneous reading/notes layout. Preserve this recognizable scholarly document-workspace language, but drastically simplify the tool density for a newcomer. Redesign for the user's own product, not a branded MarginNote clone.
Target: 1440 x 1024 landscape app viewport, flat edge-to-edge UI, natural proportions. No device frame, perspective, browser chrome, surrounding presentation canvas, OS status bar or clock. Landscape is a visual assumption, not a final platform decision.
Hierarchy: book prose occupies most of the view. One primary CTA at chapter completion, "我来讲讲". Organize with whitespace, alignment, typography and hairline dividers; subtle surface tints before borders; very restrained shadows only for the small selection popover. Actual saved excerpts may be standalone small cards like MarginNote, but no nested card grids or dashboard metrics.
Typography: 14–16px clear sans-serif UI, 20–22px Chinese serif reading text, 1.7 line-height, about 28–38 Chinese glyphs per line, title around 28–30px. Maximum two font families. Simplified Chinese must be legible and correctly written.
Hard product constraints: the minimum reading and output unit is an ENTIRE CHAPTER, which can be read over multiple sessions. The screenshot is the last screenful of a full chapter, not a short reading challenge. Selected-passage explanation and persistent marking are separate capabilities. A chapter marks list retains direct links back to original passages and optional reader notes. After completing the chapter, "我来讲讲" invites the user's own explanation of the whole chapter. No automatic answer-writing. Mindmaps are future scope: OMIT all mindmaps, node canvases, graph lines, mindmap buttons, or disabled mindmap placeholders in the new design. Also omit tests, scores, streaks, timers, advanced tool palettes, import dialogs, dashboards, AI model selectors and chatbots.
Exact common app labels: "Vibe Reading", "书库", book "学习的方式", "第三章", chapter title "理解与记忆", small "本章最后一页", "本章标记 · 6". Small selection popover contains two separate labeled actions: "解释一下" and "标记". Use subtle blue temporary selection for the selected sentence, distinct from pale yellow or pink previously saved highlights. Marks must visibly relate to their source via identical quoted text and color, not decorative connector lines.
Book body, an original sample of the final page, not the whole chapter:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
Selected sentence exactly: "理解不仅是记住结论，更是说清结论之间的联系。"
AI explanation is a small, clearly distinct supporting block:
title "解释一下"
text "记住结论，是知道“是什么”；理解结论，还要说清“为什么”，以及不同观点如何相连。"
small source label "依据本章原文", link "回到原文", close control.
Saved excerpt samples, user-created marks, NOT AI summaries:
yellow: "熟悉一个概念，并不意味着我们能够解释它。" source "本页 · 第 1 段"; optional note "我的想法：试着举一个自己的例子。"
pink: "解释需要把零散的知识重新组织起来。" source "本页 · 第 2 段".
Footer: "本章已读完"; primary "我来讲讲"; optional quiet "下一章". No midchapter percentage and no progress contradiction.
Reference source: https://www.marginnote.com/en/features/card-axis/index.html ; attached official asset https://www.marginnote.com/assets/screenshots/real_card_pivot_3view.png . Borrow visual organization only; do not reproduce its anatomy diagrams, medical text, modal, flashcards or mindmap.
Current date: 2026-11-09 Asia/Shanghai. No date or time-sensitive copy needs to appear.
DIRECTION NAME: Reading with a Margin Index.
Interpret the MarginNote reference as an elegant source-linked outline beside a spacious document. This must be structurally different from a wide right-side card sidebar.
Layout: 58px light native toolbar with Vibe Reading / 书库 left, 学习的方式 center, only typography and search icons at right. Under it, a narrow LEFT navigation margin 270px wide, light #F0F1F4, divided from the main WHITE reading canvas by one hairline. The margin is "本章标记 · 6", a small collapse arrow, and compact vertical excerpt rows separated by whitespace, not huge cards. Each row has a fine yellow or rose color strip and matching original quote; preserve the "本页 · 第 1 段" and "本页 · 第 2 段" source labels and the optional personal note on the first. An active row has a restrained blue keyline or left indicator. Do not add a separate book contents sidebar or mindmap.
Main reading canvas starts at x270. A centered reading column about 850px wide uses comfortable side margins and a compact chapter heading. Keep five prose paragraphs readable within the frame.
Place the selected-text toolbar directly above the third paragraph, compact and no more than two actions. Beneath that selected paragraph, an inline explanation expands in the reading flow, marked by a thin blue vertical line and very pale blue background; it feels like a precise margin annotation slid into the page, not a chat bubble or independent big dashboard card. Use 16px text for this block, two lines, small source label, 回到原文 and close control at its far edge. Ensure the remaining two prose paragraphs are visible below, not obstructed.
Footer spans only the main reading canvas and aligns with the reading column: 本章已读完 left, primary 我来讲讲 and quiet 下一章 right. Side margin remains a continuous surface to the bottom. Restrained cobalt accents, neutral white/gray app surfaces and native desktop typography. The saved marks in the left margin and the highlights in the page must feel like the same source-linked objects.
```

## 设计稿 3

```text
Use case: ui-mockup. Create realistic, production-quality UI with clear hierarchy, strong typography, intentional spacing. One single focused primary screen, not a feature inventory, collage, presentation board, or multiple screens.
Product: Vibe Reading, a simplified Chinese AI-assisted reading app for beginners. The user explicitly asks to reference MarginNote's actual interface. The attached official MarginNote screenshot is the visual grounding. Study its white document against a very pale neutral workspace, compact native toolbar, understated blue controls, pastel excerpt color matching, source-linked excerpt objects, and simultaneous reading/notes layout. Preserve this recognizable scholarly document-workspace language, but drastically simplify the tool density for a newcomer. Redesign for the user's own product, not a branded MarginNote clone.
Target: 1440 x 1024 landscape app viewport, flat edge-to-edge UI, natural proportions. No device frame, perspective, browser chrome, surrounding presentation canvas, OS status bar or clock. Landscape is a visual assumption, not a final platform decision.
Hierarchy: book prose occupies most of the view. One primary CTA at chapter completion, "我来讲讲". Organize with whitespace, alignment, typography and hairline dividers; subtle surface tints before borders; very restrained shadows only for the small selection popover. Actual saved excerpts may be standalone small cards like MarginNote, but no nested card grids or dashboard metrics.
Typography: 14–16px clear sans-serif UI, 20–22px Chinese serif reading text, 1.7 line-height, about 28–38 Chinese glyphs per line, title around 28–30px. Maximum two font families. Simplified Chinese must be legible and correctly written.
Hard product constraints: the minimum reading and output unit is an ENTIRE CHAPTER, which can be read over multiple sessions. The screenshot is the last screenful of a full chapter, not a short reading challenge. Selected-passage explanation and persistent marking are separate capabilities. A chapter marks list retains direct links back to original passages and optional reader notes. After completing the chapter, "我来讲讲" invites the user's own explanation of the whole chapter. No automatic answer-writing. Mindmaps are future scope: OMIT all mindmaps, node canvases, graph lines, mindmap buttons, or disabled mindmap placeholders in the new design. Also omit tests, scores, streaks, timers, advanced tool palettes, import dialogs, dashboards, AI model selectors and chatbots.
Exact common app labels: "Vibe Reading", "书库", book "学习的方式", "第三章", chapter title "理解与记忆", small "本章最后一页", "本章标记 · 6". Small selection popover contains two separate labeled actions: "解释一下" and "标记". Use subtle blue temporary selection for the selected sentence, distinct from pale yellow or pink previously saved highlights. Marks must visibly relate to their source via identical quoted text and color, not decorative connector lines.
Book body, an original sample of the final page, not the whole chapter:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
Selected sentence exactly: "理解不仅是记住结论，更是说清结论之间的联系。"
AI explanation is a small, clearly distinct supporting block:
title "解释一下"
text "记住结论，是知道“是什么”；理解结论，还要说清“为什么”，以及不同观点如何相连。"
small source label "依据本章原文", link "回到原文", close control.
Saved excerpt samples, user-created marks, NOT AI summaries:
yellow: "熟悉一个概念，并不意味着我们能够解释它。" source "本页 · 第 1 段"; optional note "我的想法：试着举一个自己的例子。"
pink: "解释需要把零散的知识重新组织起来。" source "本页 · 第 2 段".
Footer: "本章已读完"; primary "我来讲讲"; optional quiet "下一章". No midchapter percentage and no progress contradiction.
Reference source: https://www.marginnote.com/en/features/card-axis/index.html ; attached official asset https://www.marginnote.com/assets/screenshots/real_card_pivot_3view.png . Borrow visual organization only; do not reproduce its anatomy diagrams, medical text, modal, flashcards or mindmap.
Current date: 2026-11-09 Asia/Shanghai. No date or time-sensitive copy needs to appear.
DIRECTION NAME: Excerpt Tray.
Borrow MarginNote's compact floating tools and excerpt objects, but organize them in a horizontal bottom tray to maximize uninterrupted reading width. This is a distinct layout, not a sidebar.
Target viewport still 1440 x 1024. Top compact native-style toolbar about 56px has Vibe Reading and 书库 left, 学习的方式 and 第三章 center, typography control at right. White document occupies the full width above a BOTTOM excerpt tray. No left or right persistent sidebar.
Centered reading column about 1040px wide, beginning at x200, heading 理解与记忆 around y95, small 本章最后一页 at the right of heading. Use calm, clearly readable Chinese prose about 20px and all five paragraphs, but avoid excess paragraph gaps so the body fits comfortably above y700. Yellow and pink saved highlights match their respective excerpt colors below. A narrow selection toolbar 解释一下 / 标记 appears above the blue selected sentence and does not obscure text.
A pale neutral-gray dock starts around y710, height around 235px, spans full width separated by a fine hairline. At its top left the small label 本章标记 · 6, at top right a clear collapse chevron. Within it the left 650px contain TWO compact actual excerpt objects side-by-side: white rectangular cards, 6px radius, thin yellow and pink top strips, short exact quote, source location, small 回到原文 link. The first may contain the short 我的想法 note but do not make it dense.
The dock's right area separated by one vertical hairline is the current explanation, NOT a saved mark. It has title 解释一下, two lines of 16px explanation, small 依据本章原文 label, source action and close control. Keep it to about 600px width. Make the visual distinction between saved excerpts and temporary AI assistance clear while keeping one unified quiet tray.
A slim 64px footer below the tray holds 本章已读完 at left and a single cobalt primary 我来讲讲 plus quiet 下一章 at right. Use native-feeling cool grays, muted blue and the exact same document/excerpt color pairing as the reference. Empty space is fine. No dotted canvas, mindmap, connecting arrows, giant cards, floating full-screen modal or chatbot. The entire composition should feel like a mature reading instrument that a beginner can understand immediately.
```

