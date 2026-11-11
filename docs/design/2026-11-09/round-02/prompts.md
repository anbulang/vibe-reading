# 第二轮完整图像生成提示词

三个调用分别生成单一界面。均设置 `transparent_background: false`，分别附加父目录对应的设计稿作为实际图像参考。未指定不可用的模型参数。

## 设计稿 1

参考图：`../option-01.png`

```text
Use case: ui-mockup. Create realistic, production-quality UI with clear hierarchy, strong typography, intentional spacing. Design a focused primary reading screen, not a feature inventory. One single coherent app screenshot, never multiple screens or a presentation board.
Product: Vibe Reading, a Chinese AI-assisted reading app for beginners. Entire chapters are the minimum reading unit. During reading, selected passages can be explained and highlighted. Saved chapter highlights are available for organizing thoughts. After the whole chapter, the user explains the chapter in their own words through "我来讲讲". This image shows the final page of a COMPLETE chapter, with a selected sentence and its concise explanation visible. Chapter output and evidence-grounded feedback happen in later states, not simultaneously on this screen.
Target dimensions: 1440 x 1024 landscape app viewport, edge-to-edge interface. No computer/device bezel, browser chrome, perspective, mockup surround, screenshots embedded inside cards, or decorative scene. Preserve natural proportions. This is a visual surface assumption, not a commitment to the eventual platform.
Use the attached local draft as the actual visual reference and refine its layout and reading typography. Preserve its essential reading identity. Make the reading body use about 70% of the available content area. One clear primary action: "我来讲讲" at chapter completion. Only two supporting content areas maximum. No persistent app-wide sidebar. Separate with whitespace, typographic hierarchy, hairlines, and very subtle tints before using borders/shadows. No cards nested inside cards, no card grids.
Typography: UI 14–16px reference sizes; book body 20–22px, generous line height around 1.75, comfortable Chinese line length about 28–38 glyphs, title about 30px. No giant 40px body text. Max two font families: refined Song/serif Chinese prose and clean sans-serif controls. Accurate, legible simplified Chinese, consistent weight.
Common scene and exact labels: app "Vibe Reading"; back link "书库"; sample original book "学习的方式"; "第三章"; chapter title "理解与记忆"; understated position "本章最后一页"; marks entry "本章标记 · 6"; selection actions "解释一下" and "标记"; feedback source link "回到原文". Bottom states "本章已读完", primary "我来讲讲", quiet secondary "下一章". Do not show a midchapter percentage with chapter completion; this screen is at the chapter end.
Use these original Chinese paragraphs as ordinary book text, not cards:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
The selected and highlighted sentence is exactly "理解不仅是记住结论，更是说清结论之间的联系。"
Explanation text exactly: title "解释一下"; answer "记住结论，是知道“是什么”；理解结论，还要说清“为什么”，以及不同观点如何相连。"; source label "依据本章原文"; actionable link "回到原文". Clearly distinguish AI explanation from original prose. A small close control allows resuming reading. No chatbot conversation input or generic AI avatar.
Required hard constraints: full chapter context; selected-passage explanation AND marking; clear access to saved marks; whole-chapter output entry; beginner simplicity. No mindmap/knowledge graph or mindmap placeholder (future feature), no score, quiz, gamification, timer, streak, model selector, giant toolbar, motivational dashboard, charts, decorative photos, extra onboarding steps, or invented features. Avoid purple gradients and glossy marketing styling.
Today is 2026-11-09, Asia/Shanghai. No dates, clock, pricing or time-sensitive copy need to appear.

DIRECTION NAME: Quiet Paper Margin.
Grounding image role: the attached image is the existing Paper Margin draft, not content to collage.
Refine into an elegant editorial reading app in warm ivory #F8F5ED, charcoal #292B29, deep forest #285342, pale ochre selection. Flat surfaces, no paper texture, no gradients.
Layout: top bar height 60px with small Vibe Reading wordmark, library link, and book title. Left reading column around 880px including 90px generous inner margins, right annotation margin about 330px separated by a single hairline. Reading chapter eyebrow and title with calm hierarchy. All five prose paragraphs should feel part of a real full chapter's last page. The right margin has one compact marks entry at top and the concise selected-text explanation below, on the bare surface. Add a discreet close control for this contextual margin. Do not put both a marks list and explanation in the margin at once.
A refined two-action selection toolbar floats just above the selected line without covering original text. Bottom footer about 70px: small "本章已读完" left, forest filled primary "我来讲讲" right, and understated "下一章". The primary action should be clear but occupy modest space. Ensure no text is hidden behind the footer.
Keep a very calm book-first composition, generous spaces, modest UI controls, reading body 20–22px rather than huge reference typography.
```

## 设计稿 2

参考图：`../option-02.png`

```text
Use case: ui-mockup. Create realistic, production-quality UI with clear hierarchy, strong typography, intentional spacing. Design a focused primary reading screen, not a feature inventory. One single coherent app screenshot, never multiple screens or a presentation board.
Product: Vibe Reading, a Chinese AI-assisted reading app for beginners. Entire chapters are the minimum reading unit. During reading, selected passages can be explained and highlighted. Saved chapter highlights are available for organizing thoughts. After the whole chapter, the user explains the chapter in their own words through "我来讲讲". This image shows the final page of a COMPLETE chapter, with a selected sentence and its concise explanation visible. Chapter output and evidence-grounded feedback happen in later states, not simultaneously on this screen.
Target dimensions: 1440 x 1024 landscape app viewport, edge-to-edge interface. No computer/device bezel, browser chrome, perspective, mockup surround, screenshots embedded inside cards, or decorative scene. Preserve natural proportions. This is a visual surface assumption, not a commitment to the eventual platform.
Use the attached local draft as the actual visual reference and refine its layout and reading typography. Preserve its essential reading identity. Make the reading body use about 70% of the available content area. One clear primary action: "我来讲讲" at chapter completion. Only two supporting content areas maximum. No persistent app-wide sidebar. Separate with whitespace, typographic hierarchy, hairlines, and very subtle tints before using borders/shadows. No cards nested inside cards, no card grids.
Typography: UI 14–16px reference sizes; book body 20–22px, generous line height around 1.75, comfortable Chinese line length about 28–38 glyphs, title about 30px. No giant 40px body text. Max two font families: refined Song/serif Chinese prose and clean sans-serif controls. Accurate, legible simplified Chinese, consistent weight.
Common scene and exact labels: app "Vibe Reading"; back link "书库"; sample original book "学习的方式"; "第三章"; chapter title "理解与记忆"; understated position "本章最后一页"; marks entry "本章标记 · 6"; selection actions "解释一下" and "标记"; feedback source link "回到原文". Bottom states "本章已读完", primary "我来讲讲", quiet secondary "下一章". Do not show a midchapter percentage with chapter completion; this screen is at the chapter end.
Use these original Chinese paragraphs as ordinary book text, not cards:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
The selected and highlighted sentence is exactly "理解不仅是记住结论，更是说清结论之间的联系。"
Explanation text exactly: title "解释一下"; answer "记住结论，是知道“是什么”；理解结论，还要说清“为什么”，以及不同观点如何相连。"; source label "依据本章原文"; actionable link "回到原文". Clearly distinguish AI explanation from original prose. A small close control allows resuming reading. No chatbot conversation input or generic AI avatar.
Required hard constraints: full chapter context; selected-passage explanation AND marking; clear access to saved marks; whole-chapter output entry; beginner simplicity. No mindmap/knowledge graph or mindmap placeholder (future feature), no score, quiz, gamification, timer, streak, model selector, giant toolbar, motivational dashboard, charts, decorative photos, extra onboarding steps, or invented features. Avoid purple gradients and glossy marketing styling.
Today is 2026-11-09, Asia/Shanghai. No dates, clock, pricing or time-sensitive copy need to appear.

DIRECTION NAME: Notes in the Flow.
Grounding image role: the attached image is the existing Context in the Page draft, not content to collage.
Refine this into an airy white editorial app with soft white #FCFCFA, near-black #23272A, restrained cobalt #3D5BC4, minimal chrome. This is a structurally distinct inline-annotation reading direction, not the fixed margin layout.
Layout: top bar 60px with small Vibe Reading, back-to-library left, book title center-left, typography control and "本章标记 · 6" right. A centered reading column about 880px wide. Large empty side margins rather than a permanent sidebar. Compact chapter eyebrow and 30px title. "本章最后一页" is a small understated label near chapter title.
The selected third-paragraph sentence has a pale blue temporary selection (not the saved highlight color). A small white, thin-border two-action toolbar appears just above it, "解释一下" and "标记". For subtle evidence of persistent marks, a short phrase in the first paragraph may have a pale ochre underline, visually different from the current selection.
The explanation expands within the text flow immediately after the selected paragraph. Use a thin cobalt vertical line, a very subtle blue tint, concise title and two lines of explanation at readable 16px with "回到原文" and a close icon. It must remain unmistakably separate from original prose and take less than one fifth of the viewport height. Book paragraphs below remain visible, not obscured.
Bottom anchored footer 64px on page surface: small "本章已读完" left; a modest cobalt primary "我来讲讲" right and quiet "下一章". Keep all text clear of the footer. No floating chat card or side panel. Preserve the gentle single-column reading rhythm with clean alignment and readable Chinese prose.
```

## 设计稿 3

参考图：`../option-03.png`

```text
Use case: ui-mockup. Create realistic, production-quality UI with clear hierarchy, strong typography, intentional spacing. Design a focused primary reading screen, not a feature inventory. One single coherent app screenshot, never multiple screens or a presentation board.
Product: Vibe Reading, a Chinese AI-assisted reading app for beginners. Entire chapters are the minimum reading unit. During reading, selected passages can be explained and highlighted. Saved chapter highlights are available for organizing thoughts. After the whole chapter, the user explains the chapter in their own words through "我来讲讲". This image shows the final page of a COMPLETE chapter, with a selected sentence and its concise explanation visible. Chapter output and evidence-grounded feedback happen in later states, not simultaneously on this screen.
Target dimensions: 1440 x 1024 landscape app viewport, edge-to-edge interface. No computer/device bezel, browser chrome, perspective, mockup surround, screenshots embedded inside cards, or decorative scene. Preserve natural proportions. This is a visual surface assumption, not a commitment to the eventual platform.
Use the attached local draft as the actual visual reference and refine its layout and reading typography. Preserve its essential reading identity. Make the reading body use about 70% of the available content area. One clear primary action: "我来讲讲" at chapter completion. Only two supporting content areas maximum. No persistent app-wide sidebar. Separate with whitespace, typographic hierarchy, hairlines, and very subtle tints before using borders/shadows. No cards nested inside cards, no card grids.
Typography: UI 14–16px reference sizes; book body 20–22px, generous line height around 1.75, comfortable Chinese line length about 28–38 glyphs, title about 30px. No giant 40px body text. Max two font families: refined Song/serif Chinese prose and clean sans-serif controls. Accurate, legible simplified Chinese, consistent weight.
Common scene and exact labels: app "Vibe Reading"; back link "书库"; sample original book "学习的方式"; "第三章"; chapter title "理解与记忆"; understated position "本章最后一页"; marks entry "本章标记 · 6"; selection actions "解释一下" and "标记"; feedback source link "回到原文". Bottom states "本章已读完", primary "我来讲讲", quiet secondary "下一章". Do not show a midchapter percentage with chapter completion; this screen is at the chapter end.
Use these original Chinese paragraphs as ordinary book text, not cards:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
The selected and highlighted sentence is exactly "理解不仅是记住结论，更是说清结论之间的联系。"
Explanation text exactly: title "解释一下"; answer "记住结论，是知道“是什么”；理解结论，还要说清“为什么”，以及不同观点如何相连。"; source label "依据本章原文"; actionable link "回到原文". Clearly distinguish AI explanation from original prose. A small close control allows resuming reading. No chatbot conversation input or generic AI avatar.
Required hard constraints: full chapter context; selected-passage explanation AND marking; clear access to saved marks; whole-chapter output entry; beginner simplicity. No mindmap/knowledge graph or mindmap placeholder (future feature), no score, quiz, gamification, timer, streak, model selector, giant toolbar, motivational dashboard, charts, decorative photos, extra onboarding steps, or invented features. Avoid purple gradients and glossy marketing styling.
Today is 2026-11-09, Asia/Shanghai. No dates, clock, pricing or time-sensitive copy need to appear.

DIRECTION NAME: Night Reading Dock.
Grounding image role: the attached image is the existing After Hours Reading draft, not content to collage.
Refine it into a quiet, deeply readable evening reading app. Dark charcoal green background #17201E; book text warm ivory #E4E2D6, subdued secondary text #ACB8AF, restrained soft sage #B3CCB4 for primary action. Use polished flat surfaces, subtle divider lines and almost no shadow. This layout is structurally distinct: a centered uninterrupted reading column and a compact explanation dock at the bottom, not a permanent side panel and not an inline insertion.
Top navigation about 60px: Vibe Reading and 书库 on left, book title 学习的方式, discreet typography control and 本章标记 · 6 on the right. Center a comfortable reading column approximately 920px wide within generous margins. Label 第三章 and large but calm title 理解与记忆. Small 本章最后一页 near the title.
Keep all five prose paragraphs visible above the bottom dock at a comfortable 20–22px scale and generous line-height. The selected sentence in the third paragraph has a restrained desaturated sage selection fill; the small two-action selection toolbar 解释一下 / 标记 floats immediately above it, preserving text readability. A separate saved short mark may use a fine amber underline to distinguish it from the active selection.
Place a compact explanation dock beneath the reading body, around 155px high and not overlapping any book text, occupying less than 20% of viewport height. Dock surface slightly lighter than background. Use a horizontal composition with the title 解释一下 and small 依据本章原文 at left, the two-line explanation in the broad central area, and 回到原文 plus a close control at right. No chat input and no large AI icon.
A very slim bottom footer below the explanation dock says 本章已读完 at left; the one primary sage-filled button 我来讲讲 at right, with quiet 下一章 secondary. The main prose remains the visual focus and the dock is easily dismissible. Elegant Chinese editorial typography, balanced whitespace, impeccable alignment, and restrained control sizes. Night reading should feel calm and sophisticated, never like a coding dashboard or game interface.
```

