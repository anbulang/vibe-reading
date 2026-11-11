# 阅读 App 设计稿提示词

日期：2026-11-09。按本轮主聊天中图片实际展示顺序编号。

生成方式：内置 `image_gen.imagegen`。用户请求 GPT-image-6；可用接口没有模型选择或型号核验字段，实际模型未确认。未调用 CLI/API 替代型号。

## 第 1 张

图片：`option-01.png`

内部方向名：Paper Margin

```text
Use case: ui-mockup.
Create a realistic, production-quality Chinese reading app UI concept. Design a focused primary screen, not a feature inventory. Clear hierarchy, meticulous typography, purposeful whitespace, excellent legibility. This is a new product named "Vibe Reading", not a clone of MarginNote.
TARGET DIMENSIONS: one flat 1440 x 1024 landscape native application viewport. Fill the canvas edge-to-edge with app content. No device frame, no browser chrome, no perspective, no surrounding presentation board. One coherent interface, no collage or multiple screens.
USER AND GOAL: adult beginner reading complete book chapters across literature, technical, education, history. Easy to start, reading is the dominant experience. Selection explanation and persistent highlights are MVP. At chapter completion the reader can explain the WHOLE chapter in their own words ("我来讲讲") and receive evidence-grounded feedback in a later state. Do NOT show that later state now.
EXACT SAME SCENE FOR ALL DIRECTIONS: currently reading the complete third chapter of a sample original nonfiction book, chapter progress 64%, six saved chapter highlights. A sentence is selected and the user is viewing a concise explanation in one contextual area. Long-form text continues naturally below viewport. Show a visible but secondary chapter-level "我来讲讲" entry, with no automatic quiz or forced interruption.
REQUIRED UI COPY, render polished accurate Simplified Chinese: "书库", "学习的方式", "第三章", "理解与记忆", "本章 64%", "本章标记 · 6", "解释一下", "标记", "我来讲讲", "回到原文".
BOOK BODY, use these exact original sentences as flowing paragraphs, not cards:
"读完一章，不等于已经理解这一章。熟悉的词语和顺畅的叙述，常常让我们以为自己掌握了其中的道理。"
"当我们试着向别人解释时，原本模糊的地方才会显现。一个概念为什么成立，它与前面的观点有什么关系，又可以用在哪些情境里？"
"理解不是记住结论，而是能够说明结论之间的联系。我们可以停下来，把这一章的主要观点重新串起来，再用一个自己的例子加以说明。"
"标记可以留下阅读时的注意，也可以保存一个尚未解决的问题。再次回到原文，我们不仅是在寻找答案，也是在检查自己的解释是否有依据。"
"A LITTLE MORE CHINESE BODY can continue naturally if necessary, never lorem ipsum."
Selected sentence in third paragraph: "理解不是记住结论，而是能够说明结论之间的联系。"
EXPLANATION COPY: heading "解释一下"; answer "记住结论，是知道“是什么”；理解结论，还包括说清“为什么”，以及它与其他观点怎样相连。"; subtle source label "依据本章原文"; link "回到原文". No chat input box, no infinite chat, no AI avatar.
TOOLING: small precise outline icons only, one focused selection toolbar "解释一下  标记". One or two supporting areas maximum. Chapter marks accessible but not an extra simultaneous panel. Text is comfortable reading size ~20–22px at target viewport, UI labels14–16px, max 2 font families, readable Chinese line lengths. Body occupies most of screen; annotations use generous breathing room.
HARD CONSTRAINTS: full chapter context, selected-passage explanation AND marking, chapter-level output entry. No mind map or knowledge graph (future feature), no map placeholder, no scores, timers, streaks, gamification, model selector, AI settings, dashboard metrics, decorative illustrations, gradients, giant marketing typography, card grids or cards within cards. Preserve an uncluttered reading rhythm.
Today is 2026-11-09 Asia/Shanghai; no dates or clock needed in the UI.
DIRECTION NAME: Paper Margin.
VISUAL SYSTEM: elegant book editorial reading room; warm ivory #F8F5ED, deep forest #274B3E accents, charcoal typography, pale ochre highlights. Refined Chinese Song-style serif for book text and clean sans-serif for UI. Crisp, modern, restrained, no paper texture or skeuomorphic page curls.
LAYOUT: a quiet 64px global top strip with small wordmark and back-to-library on left. A generously padded book column ~760px wide starts around x160. Small chapter label above a beautifully restrained ~32px chapter heading. Reading progress tucked into the top right of the reading column. On the far right a slim fixed 320px contextual margin, lightly divided from the book by a hairline; explanation lives directly on this margin surface, not inside a floating card. "解释一下" is active, "本章标记 · 6" is a single secondary header entry. A short highlighted sentence in the reading column is linked to that explanation. Compact selection toolbar above the highlight with two text actions. Give body text exceptionally calm leading and indentation. A small bottom chapter navigation strip includes the secondary chapter-level action "我来讲讲" in forest ink. The predominant impression is a beautiful readable book with quiet margin help, not a study dashboard.
Make every Chinese glyph readable and intentional; minimize unneeded copy.
```

## 第 2 张

图片：`option-02.png`

内部方向名：Context in the Page

```text
Use case: ui-mockup.
Create a realistic, production-quality Chinese reading app UI concept. Design a focused primary screen, not a feature inventory. Clear hierarchy, meticulous typography, purposeful whitespace, excellent legibility. This is a new product named "Vibe Reading", not a clone of MarginNote.
TARGET DIMENSIONS: one flat 1440 x 1024 landscape native application viewport. Fill the canvas edge-to-edge with app content. No device frame, no browser chrome, no perspective, no surrounding presentation board. One coherent interface, no collage or multiple screens.
USER AND GOAL: adult beginner reading complete book chapters across literature, technical, education, history. Easy to start, reading is the dominant experience. Selection explanation and persistent highlights are MVP. At chapter completion the reader can explain the WHOLE chapter in their own words ("我来讲讲") and receive evidence-grounded feedback in a later state. Do NOT show that later state now.
EXACT SAME SCENE FOR ALL DIRECTIONS: currently reading the complete third chapter of a sample original nonfiction book, chapter progress 64%, six saved chapter highlights. A sentence is selected and the user is viewing a concise explanation in one contextual area. Long-form text continues naturally below viewport. Show a visible but secondary chapter-level "我来讲讲" entry, with no automatic quiz or forced interruption.
REQUIRED UI COPY, render polished accurate Simplified Chinese: "书库", "学习的方式", "第三章", "理解与记忆", "本章 64%", "本章标记 · 6", "解释一下", "标记", "我来讲讲", "回到原文".
BOOK BODY, use these exact original sentences as flowing paragraphs, not cards:
"读完一章，不等于已经理解这一章。熟悉的词语和顺畅的叙述，常常让我们以为自己掌握了其中的道理。"
"当我们试着向别人解释时，原本模糊的地方才会显现。一个概念为什么成立，它与前面的观点有什么关系，又可以用在哪些情境里？"
"理解不是记住结论，而是能够说明结论之间的联系。我们可以停下来，把这一章的主要观点重新串起来，再用一个自己的例子加以说明。"
"标记可以留下阅读时的注意，也可以保存一个尚未解决的问题。再次回到原文，我们不仅是在寻找答案，也是在检查自己的解释是否有依据。"
"A LITTLE MORE CHINESE BODY can continue naturally if necessary, never lorem ipsum."
Selected sentence in third paragraph: "理解不是记住结论，而是能够说明结论之间的联系。"
EXPLANATION COPY: heading "解释一下"; answer "记住结论，是知道“是什么”；理解结论，还包括说清“为什么”，以及它与其他观点怎样相连。"; subtle source label "依据本章原文"; link "回到原文". No chat input box, no infinite chat, no AI avatar.
TOOLING: small precise outline icons only, one focused selection toolbar "解释一下  标记". One or two supporting areas maximum. Chapter marks accessible but not an extra simultaneous panel. Text is comfortable reading size ~20–22px at target viewport, UI labels14–16px, max 2 font families, readable Chinese line lengths. Body occupies most of screen; annotations use generous breathing room.
HARD CONSTRAINTS: full chapter context, selected-passage explanation AND marking, chapter-level output entry. No mind map or knowledge graph (future feature), no map placeholder, no scores, timers, streaks, gamification, model selector, AI settings, dashboard metrics, decorative illustrations, gradients, giant marketing typography, card grids or cards within cards. Preserve an uncluttered reading rhythm.
Today is 2026-11-09 Asia/Shanghai; no dates or clock needed in the UI.
DIRECTION NAME: Context in the Page.
VISUAL SYSTEM: airy contemporary reading app, crisp soft white #FCFCFA, near-black #23272A, restrained cobalt #3D5BC4, pale periwinkle selection tint. Subtle black Chinese Song-style serif reading text, modern sans-serif controls. Editorial precision, zero gradients, no dramatic shadows.
LAYOUT: immersive single continuous reading column centered within the wide canvas, max width ~850px. A quiet narrow left edge with a back arrow plus "书库"; top app bar has small "Vibe Reading", book title, typography button, and right "本章标记 · 6". Chapter heading at top of the column, progress as understated text with tiny rule. The key innovation is IN-CONTEXT explanation: immediately after the selected sentence, a compact expandable annotation opens IN THE DOCUMENT FLOW, indented slightly with a thin cobalt vertical rule. The reader sees the source paragraph above and the following paragraph below. Label it "解释一下", show the exact short explanation, source link, and a small close control. Use the page surface plus an extremely subtle tint, not a raised card. The selection has a tiny white outlined toolbar with two text actions "解释一下" and "标记". There is NO right sidebar. Spare left/right margins retain spaciousness; no oversized navigation panel. At the bottom fixed strip show a quiet current chapter label on left and one modest "我来讲讲" action on right. Book body remains dominant; the expanded explanation takes less than a quarter of the viewport. The visual identity should be unmistakably different from a split-column paper reader, with a quiet inline-document interaction.
Only present the current reading state. Keep every required Chinese label accurate and legible, avoid incidental English subheads, date/time, tiny legal text or promotional copy.
```

## 第 3 张

图片：`option-03.png`

内部方向名：Quiet Night Desk

```text
Use case: ui-mockup.
Create a realistic, production-quality Chinese reading app UI concept. Design a focused primary screen, not a feature inventory. Clear hierarchy, meticulous typography, purposeful whitespace, excellent legibility. This is a new product named "Vibe Reading", not a clone of MarginNote.
TARGET DIMENSIONS: one flat 1440 x 1024 landscape native application viewport. Fill the canvas edge-to-edge with app content. No device frame, no browser chrome, no perspective, no surrounding presentation board. One coherent interface, no collage or multiple screens.
USER AND GOAL: adult beginner reading complete book chapters across literature, technical, education, history. Easy to start, reading is the dominant experience. Selection explanation and persistent highlights are MVP. At chapter completion the reader can explain the WHOLE chapter in their own words ("我来讲讲") and receive evidence-grounded feedback in a later state. Do NOT show that later state now.
EXACT SAME SCENE FOR ALL DIRECTIONS: currently reading the complete third chapter of a sample original nonfiction book, chapter progress 64%, six saved chapter highlights. A sentence is selected and the user is viewing a concise explanation in one contextual area. Long-form text continues naturally below viewport. Show a visible but secondary chapter-level "我来讲讲" entry, with no automatic quiz or forced interruption.
REQUIRED UI COPY, render polished accurate Simplified Chinese: "书库", "学习的方式", "第三章", "理解与记忆", "本章 64%", "本章标记 · 6", "解释一下", "标记", "我来讲讲", "回到原文".
BOOK BODY, use these exact original sentences as flowing paragraphs, not cards:
"读完一章，不等于已经理解这一章。熟悉的词语和顺畅的叙述，常常让我们以为自己掌握了其中的道理。"
"当我们试着向别人解释时，原本模糊的地方才会显现。一个概念为什么成立，它与前面的观点有什么关系，又可以用在哪些情境里？"
"理解不是记住结论，而是能够说明结论之间的联系。我们可以停下来，把这一章的主要观点重新串起来，再用一个自己的例子加以说明。"
"标记可以留下阅读时的注意，也可以保存一个尚未解决的问题。再次回到原文，我们不仅是在寻找答案，也是在检查自己的解释是否有依据。"
"A LITTLE MORE CHINESE BODY can continue naturally if necessary, never lorem ipsum."
Selected sentence in third paragraph: "理解不是记住结论，而是能够说明结论之间的联系。"
EXPLANATION COPY: heading "解释一下"; answer "记住结论，是知道“是什么”；理解结论，还包括说清“为什么”，以及它与其他观点怎样相连。"; subtle source label "依据本章原文"; link "回到原文". No chat input box, no infinite chat, no AI avatar.
TOOLING: small precise outline icons only, one focused selection toolbar "解释一下  标记". One or two supporting areas maximum. Chapter marks accessible but not an extra simultaneous panel. Text is comfortable reading size ~20–22px at target viewport, UI labels14–16px, max 2 font families, readable Chinese line lengths. Body occupies most of screen; annotations use generous breathing room.
HARD CONSTRAINTS: full chapter context, selected-passage explanation AND marking, chapter-level output entry. No mind map or knowledge graph (future feature), no map placeholder, no scores, timers, streaks, gamification, model selector, AI settings, dashboard metrics, decorative illustrations, gradients, giant marketing typography, card grids or cards within cards. Preserve an uncluttered reading rhythm.
Today is 2026-11-09 Asia/Shanghai; no dates or clock needed in the UI.
DIRECTION NAME: Quiet Night Desk.
VISUAL SYSTEM: sophisticated warm dark reading mode, matte charcoal #1D2324 with warm off-white #E7E4DB body text, muted jade #8EC9B5 for active controls, understated slate dividers, gentle desaturated amber selected text. High accessible contrast without pure white glare, no glow, neon, gradients or glassmorphism. Chinese serif text with humanist sans-serif UI.
LAYOUT STRATEGY: a nearly full-width uncluttered reading stage with the book column centered slightly left, generous 160px outer margins. Narrow unobtrusive top bar displays the wordmark, back-to-library, book title, "本章标记 · 6", and small text-size control. Chapter label/title and chapter progress are calm and compact, not a hero marketing heading. The selected sentence is visible approximately at vertical midpoint with the precise two-action selection toolbar above it.
The explanation is presented as a LOW, DOCKED READING TRAY across the lower portion of the viewport, ~200px high, aligned to the reading column and clearly separated with a thin line and subtly lighter charcoal surface. It must remain visually distinct from book prose: left small heading "解释一下", the exact explanation in two comfortable lines, a source link, and a close control at far right. The upper ~70% remains open book text. The tray is an intentional contextual bottom shelf, not a chat widget or modal. It occupies its own layout space instead of obscuring a selected sentence. At its base a very slim persistent footer provides chapter navigation and a quiet "我来讲讲" text-button; no bright giant CTA.
No sidebar, no card grids, no floating circular buttons, no complex top toolbars. Let this design feel like a focused night reading environment in which help arrives at the bottom and then folds away. Include all exact required Chinese labels, comfortable line length, accurate Chinese glyphs, and the same sample chapter and 64% progress as the other directions.
```

