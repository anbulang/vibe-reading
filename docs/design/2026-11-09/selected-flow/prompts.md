# 已选方向的流程细化提示词

全部请求引用用户已选的 `../round-03/option-01.png`，使用 `transparent_background: false`。未传入不可用的模型选择参数。

## 回看章节标记

```text
Use case: ui-mockup / continuation of an approved visual design.
Create one realistic, production-quality app screenshot. The attached image is the EXACT USER-SELECTED visual target, the first displayed result of the latest design set. Continue this exact design, not a new direction. Preserve its product identity, white book surface, pale gray right rail, restrained cobalt-blue actions, fine dividers, native-style top toolbar, Chinese serif prose and clean sans-serif controls. Never create a collage or a presentation board.
Target dimensions: match the reference 1487 x 1058 landscape. App UI fills frame edge to edge. No browser chrome, device bezel, perspective, surrounding shadow or OS status bar. Same header ~65px, footer ~90px, main left document about 990px wide and right panel about 497px wide. Left reading area has ~95px side padding and 26px reference-scale Chinese serif prose, spacious line spacing. Right UI has 18–22px readable reference-scale text. Do not shrink everything to fit.
Product: Vibe Reading, simplified AI-assisted reading for beginners, inspired by MarginNote's excerpt-source linkage. The user has approved this exact split layout. Preserve top bar: book icon + "Vibe Reading", "书库", breadcrumb "学习的方式 › 第三章 理解与记忆", minimal typography and search controls.
Left book heading: "第三章", large "理解与记忆", small "本章最后一页"; five paragraphs exactly as in the reference. This is the last screenful of a COMPLETE chapter, not a fragment-based learning unit.
Original book paragraphs:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
Use the same original-book text, line-wrapping rhythm, type weight, colors and margins as the selected reference. Yellow saved highlight for "熟悉一个概念，并不意味着我们能够解释它。"; pale rose saved highlight for "解释需要把零散的知识重新组织起来。". Only show a selection toolbar if the specific screen state below requests it. Temporary blue selection in the reference should disappear when the user is no longer selecting text.
Core product logic across all states: whole-chapter reading -> optional marks -> user explains chapter in own words -> feedback identifies a single evidence-backed gap -> return to original -> revise own words. No AI-written answer, no model picker, no quiz scores, no exam passes, no timer or streak. Mindmaps are explicitly FUTURE and must be absent, including any placeholder graph button.
Right rail must show only its current task, not marks, explanation, input and feedback all simultaneously. No extra global page/routes or modal windows. One obvious primary bottom-right button appropriate to current state. Keep "下一章" as a quiet secondary escape. Avoid generic chatbot UI, dashboard cards, decorative illustrations, overnested containers or marketing copy.
This is a static UX design, not a claim of implemented AI. Current date 2026-11-09 Asia/Shanghai, no date or timestamp needs to appear.

SCREEN STATE NAME: Review Chapter Marks.
Precisely adapt the approved screenshot to show the user reviewing saved marks just before starting their own whole-chapter explanation.
Keep left book and header/footer layout exactly the same, but remove the blue text selection, its floating "解释一下 / 标记" toolbar, and the temporary AI explanation card. Leave all book paragraphs visible.
Right rail is headed "本章标记 · 6" with a small collapse chevron. Under it a small quiet label "按原文顺序". Show THREE restrained source-linked excerpt cards, same white fill, fine border, subtle 6px corners and pastel top strips as the selected image:
First: yellow stripe, quote "熟悉一个概念，并不意味着我们能够解释它。" Small source "本页 · 第 1 段" and blue "回到原文". Below a thin divider, a personal note "我的想法：试着举一个自己的例子。" with a small unobtrusive edit pencil from a consistent icon family.
Second: pale rose stripe, quote "解释需要把零散的知识重新组织起来。" source "本页 · 第 2 段", link "回到原文". Quiet small text action "添加想法".
Third: pale yellow stripe, quote "如果讲述停在某个地方，可以回到原文寻找依据。" source "本页 · 第 4 段", link "回到原文". Quiet small text action "添加想法". Match this quote with a subtle yellow highlight in paragraph four on the left.
These are actual personal excerpt objects, not auto-generated summary cards. No automatic titles, grouping tools, drag handles, tags, color picker or mindmap.
Leave a calm area below the cards, with one short 16px coaching line "回看标记，整理自己的讲述顺序。" No tutorial banner.
Footer unchanged: left circle-check icon and "本章已读完"; right quiet "下一章" then one blue "我来讲讲" button. Match reference typography, spacing and visual polish closely.
```

## 用自己的话讲述

```text
Use case: ui-mockup / continuation of an approved visual design.
Create one realistic, production-quality app screenshot. The attached image is the EXACT USER-SELECTED visual target, the first displayed result of the latest design set. Continue this exact design, not a new direction. Preserve its product identity, white book surface, pale gray right rail, restrained cobalt-blue actions, fine dividers, native-style top toolbar, Chinese serif prose and clean sans-serif controls. Never create a collage or a presentation board.
Target dimensions: match the reference 1487 x 1058 landscape. App UI fills frame edge to edge. No browser chrome, device bezel, perspective, surrounding shadow or OS status bar. Same header ~65px, footer ~90px, main left document about 990px wide and right panel about 497px wide. Left reading area has ~95px side padding and 26px reference-scale Chinese serif prose, spacious line spacing. Right UI has 18–22px readable reference-scale text. Do not shrink everything to fit.
Product: Vibe Reading, simplified AI-assisted reading for beginners, inspired by MarginNote's excerpt-source linkage. The user has approved this exact split layout. Preserve top bar: book icon + "Vibe Reading", "书库", breadcrumb "学习的方式 › 第三章 理解与记忆", minimal typography and search controls.
Left book heading: "第三章", large "理解与记忆", small "本章最后一页"; five paragraphs exactly as in the reference. This is the last screenful of a COMPLETE chapter, not a fragment-based learning unit.
Original book paragraphs:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
Use the same original-book text, line-wrapping rhythm, type weight, colors and margins as the selected reference. Yellow saved highlight for "熟悉一个概念，并不意味着我们能够解释它。"; pale rose saved highlight for "解释需要把零散的知识重新组织起来。". Only show a selection toolbar if the specific screen state below requests it. Temporary blue selection in the reference should disappear when the user is no longer selecting text.
Core product logic across all states: whole-chapter reading -> optional marks -> user explains chapter in own words -> feedback identifies a single evidence-backed gap -> return to original -> revise own words. No AI-written answer, no model picker, no quiz scores, no exam passes, no timer or streak. Mindmaps are explicitly FUTURE and must be absent, including any placeholder graph button.
Right rail must show only its current task, not marks, explanation, input and feedback all simultaneously. No extra global page/routes or modal windows. One obvious primary bottom-right button appropriate to current state. Keep "下一章" as a quiet secondary escape. Avoid generic chatbot UI, dashboard cards, decorative illustrations, overnested containers or marketing copy.
This is a static UX design, not a claim of implemented AI. Current date 2026-11-09 Asia/Shanghai, no date or timestamp needs to appear.

SCREEN STATE NAME: Explain the Whole Chapter in Your Own Words.
This is the next state of the SAME approved app. Keep the left book area, column widths, header, serif text and saved yellow/rose highlights exactly consistent with the selected image. Remove the temporary blue selection, the floating selected-text popover and the AI explanation card, because the reader is now writing.
Replace only the right rail content with a focused writing space:
Top row "我来讲讲" in a clear 24px semibold sans-serif, small quiet "返回标记" link at far right.
Below it, a compact gray context line "第三章 · 理解与记忆".
A concise prompt, set at 18px with comfortable line spacing, exactly:
"假设对方没读过这一章，用自己的话讲清核心内容、它们之间的联系，以及你的理解。"
Smaller secondary line: "可以举例，也可以写下还没想明白的地方。"
Then the small field label "我的讲述".
A large white MULTILINE TEXT AREA occupies the majority of the remaining right panel height, roughly y340–800, with a subtle blue focus outline, 6px corner radius, 20px legible input text and generous 20px padding. This is a user's editable draft, not a generated answer or chat message. Put this exact sample user-written text near the top of the text area, naturally wrapped:
"这一章区分了熟悉和理解。只是看着眼熟，不代表能向别人讲清楚。

讲述能暴露模糊的地方；遇到卡住的地方，就回到原文寻找依据，再尝试讲清楚。"
Leave substantial empty writable area beneath, with a thin text caret after the last sentence, no content-length limit, no word counter, no prewritten essay.
Below the textarea, one lightweight collapsed disclosure row with bookmark icon "查看本章标记（6）" and a small downward chevron. Keep actual mark cards hidden in this state so writing remains the focus. No separate chat input, no AI-writing button, no template suggestions.
Footer across bottom: on left a discreet check icon and "草稿已保存"; far right quiet "下一章" and the single cobalt primary "看看反馈". DO NOT show the prior "我来讲讲" button again. The layout should make it immediately clear that the next action submits the user's own whole-chapter explanation and that their draft is safe while checking sources.
```

## 反馈与原文补读

```text
Use case: ui-mockup / continuation of an approved visual design.
Create one realistic, production-quality app screenshot. The attached image is the EXACT USER-SELECTED visual target, the first displayed result of the latest design set. Continue this exact design, not a new direction. Preserve its product identity, white book surface, pale gray right rail, restrained cobalt-blue actions, fine dividers, native-style top toolbar, Chinese serif prose and clean sans-serif controls. Never create a collage or a presentation board.
Target dimensions: match the reference 1487 x 1058 landscape. App UI fills frame edge to edge. No browser chrome, device bezel, perspective, surrounding shadow or OS status bar. Same header ~65px, footer ~90px, main left document about 990px wide and right panel about 497px wide. Left reading area has ~95px side padding and 26px reference-scale Chinese serif prose, spacious line spacing. Right UI has 18–22px readable reference-scale text. Do not shrink everything to fit.
Product: Vibe Reading, simplified AI-assisted reading for beginners, inspired by MarginNote's excerpt-source linkage. The user has approved this exact split layout. Preserve top bar: book icon + "Vibe Reading", "书库", breadcrumb "学习的方式 › 第三章 理解与记忆", minimal typography and search controls.
Left book heading: "第三章", large "理解与记忆", small "本章最后一页"; five paragraphs exactly as in the reference. This is the last screenful of a COMPLETE chapter, not a fragment-based learning unit.
Original book paragraphs:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
Use the same original-book text, line-wrapping rhythm, type weight, colors and margins as the selected reference. Yellow saved highlight for "熟悉一个概念，并不意味着我们能够解释它。"; pale rose saved highlight for "解释需要把零散的知识重新组织起来。". Only show a selection toolbar if the specific screen state below requests it. Temporary blue selection in the reference should disappear when the user is no longer selecting text.
Core product logic across all states: whole-chapter reading -> optional marks -> user explains chapter in own words -> feedback identifies a single evidence-backed gap -> return to original -> revise own words. No AI-written answer, no model picker, no quiz scores, no exam passes, no timer or streak. Mindmaps are explicitly FUTURE and must be absent, including any placeholder graph button.
Right rail must show only its current task, not marks, explanation, input and feedback all simultaneously. No extra global page/routes or modal windows. One obvious primary bottom-right button appropriate to current state. Keep "下一章" as a quiet secondary escape. Avoid generic chatbot UI, dashboard cards, decorative illustrations, overnested containers or marketing copy.
This is a static UX design, not a claim of implemented AI. Current date 2026-11-09 Asia/Shanghai, no date or timestamp needs to appear.

SCREEN STATE NAME: Feedback and Return to the Source.
This is the feedback state immediately after the user submitted their own whole-chapter explanation. Preserve the approved top bar, 2:1 split, white book page, subtle-gray right rail, serif typography, positions and bottom action bar exactly.
Remove the floating selection toolbar and temporary AI explanation card. Keep yellow and rose saved marks in the book. The third paragraph sentence "理解不仅是记住结论，更是说清结论之间的联系。" is now softly highlighted with pale blue to indicate the source location targeted by feedback; it is a source focus, not an editable selection. No handles, no popover, no arrows across the screen.
Right panel:
Top title "讲述反馈" in 24px semibold, small context line "第三章 · 理解与记忆".
Below a small understated collapsed row "查看我的讲述" with chevron. Do not put a whole copy of the draft on screen.
Use a spacious vertical editorial layout with modest section headings, whitespace and fine dividers, not nested dashboard cards.
First section, heading "你已经讲清楚". Text exactly:
"你区分了熟悉和理解，也说明了讲述、发现模糊、回看原文的过程。"
Second section, heading "一个值得再想的问题". Text exactly:
"怎样说明不同观点之间的联系，而不只是分别复述每个结论？"
This is ONE concrete gap, no score and no pass/fail judgment. Do not add additional questions.
Third section, small heading "原文依据". A restrained quoted-source block with a thin blue left rule and pale blue tint, exact text:
"理解不仅是记住结论，更是说清结论之间的联系。"
Under it source location "本页 · 第 3 段" and a clear blue "回到原文" action with source-link icon. This must visually correspond to the focused sentence in the left book.
Keep generous breathing room below. Near bottom of right rail a very quiet text link "这条反馈不对". Do not include AI-generated rewritten answers, sample essays, percentage scores, checklists of missed points, medals, graphs or a chatbot.
Footer left check icon and "讲述已保存"; right quiet "下一章" and ONE cobalt primary button "修改后再讲". The composition should communicate a gentle next step: look at the original source and improve your own explanation, while keeping the source text, personal marks and writing history intact.
```

