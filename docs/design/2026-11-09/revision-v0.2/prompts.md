# v0.2 完整提示词

每次调用均设置 `transparent_background: false`，未传入不可用的模型选择参数。

## 阅读与选段连续聊天

实际图像参考：第三轮 option-01.png（用户选定）。

```text
Use case: ui-mockup. Create one realistic, production-quality, simplified Chinese reading application screenshot. Continue the visual language of the attached user-selected Vibe Reading reference: white book surface, soft light-gray work area, clean cobalt-blue actions, restrained source-linked highlights, fine dividers, clear Chinese serif reading prose and sans-serif UI. But change its INFORMATION ARCHITECTURE according to the user's corrections below.
Target dimensions 1487 x 1058 landscape, tablet-friendly interaction, edge-to-edge app UI without a tablet device, stylus object, hands, bezel, browser/OS chrome or perspective. This is a landscape pen-capable app exploration, not a final platform commitment.
MOST IMPORTANT CHANGE: REMOVE THE ENTIRE BOTTOM BAR FROM THE REFERENCE. No "本章已读完", no "我来讲讲", no chapter-completion strip, no forced practice action in the reading surface. Reading content extends naturally to the bottom. Practice lives in a DIFFERENT WORKBOOK DESTINATION.
New shared top toolbar ~64px: Vibe Reading wordmark and modest book icon; navigation "书库", "阅读", "练习册"; current book "学习的方式"; typography and a small pen tool control. Use native-looking icons and ample touch targets, not a row of tiny cryptic tools.
The book reader still favors a broad document on the left and contextual help on the right. One primary task per screenshot. Avoid dashboard tiles, tutorial banners, giant cards, nested cards, excessive shadows, purple gradients, floating modals and decorative artwork.
Typography: readable UI 16–18px reference scale and serif Chinese reading prose about 24–26px reference scale; comfortable 1.65 line height and ~28–35 Chinese glyphs per reading line. Two families maximum. Correct simplified Chinese.
Confirmed revised product requirements:
1. A passage explanation opens a conversational exploration thread, with source excerpt pinned at top, multi-turn follow-ups, a real message composer and citations back to the current book. Closing chat preserves reading position and the thread.
2. At a chapter boundary AI organizes ALL chapter marks into a chapter structure, optionally supplements important UNMARKED points grounded in the whole chapter. Right-edge AI icon gives a discreet status hint; no interruption. Once finished the structure becomes a draft automatically stored in the separate workbook. AI-supplemented nodes are visually labeled differently from user marks, every node has a source, the user can adjust it. The current example has 6 user marks and 2 AI-added points. Do NOT write the user's complete answer for them.
3. Imported files are automatically detected and logically divided into chapters, while preserving the original document. Chapter navigation must be visible and plausible, e.g. a "目录" control and "第三章 / 共 12 章". Avoid exposing parsing implementation details in the product UI. Manual boundary correction exists off-screen.
4. Reading and output practice are separate destinations. Absolutely no footer completion/lecture CTA in reader. Workbook uses whole-chapter explanation practice.
5. Pen support is real in the design: handwritten annotations on book pages and a writable practice canvas. Pen-writing and text-selection modes should be distinguishable, readable handwriting, undo/eraser available when writing. Existing ink anchors to source and does not cover prose. No keyboard-only output limitation.
The learning activity is named "讲解练习" inside "练习册". It supports explaining in one's own words with or without a chapter outline. No quiz grades, percent scores, pass/fail badge, timed test, streak, or AI answer-writing button.
Original illustrative final-page prose from the full chapter:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
Book title "学习的方式", chapter "理解与记忆". Source labels can refer to visible paragraphs as "本页 · 第 3 段". Use these original paragraphs as book text, not textbook diagrams or medical content from MarginNote.
Current date 2026-11-09 Asia/Shanghai; no date or clock needs to be visible. The source is a style reference ONLY: its old bottom action bar and in-reader output flow are explicitly superseded.
SCREEN NAME: Read and Explore a Passage.
Show the new READING destination with "阅读" selected in the top navigation, "练习册" available as a separate navigation item. Most of the screen is an uninterrupted book reader on the left (~970px); a 500px conversational side panel is open on the right. No footer across the app.
Book area has a compact "目录" control, quiet "第三章 / 共 12 章", heading "理解与记忆", and all five original paragraphs arranged naturally with generous margins. Saved yellow and pale pink highlights remain, and the third-paragraph sentence is softly focused blue as the source for this conversation. Do not show a selection popover after chat is already open.
In the outer book margin, show a small authentic blue handwritten annotation "背下来 ≠ 真理解" with a hand-drawn curved underline. Keep it clear of printed prose. A discreet pen icon in the book's top controls makes pen support evident, but don't show an active drawing toolbar simultaneously with text selection.
Right side panel title "聊聊这段", back-to-marks icon and close X. Immediately below pin a slim source excerpt block:
"理解不仅是记住结论，更是说清结论之间的联系。"
small source link "第三章 · 回到原文".
Below show a mature, calm multi-turn chat with clear space between speakers, no avatars or cartoon robots:
AI text (left-aligned, mostly on base surface): "记住结论，是知道“是什么”；理解还要说清“为什么”，以及不同观点如何相连。"
A small blue citation link "本章依据".
User message (restrained pale-blue bubble on the right): "那背下来，就算理解了吗？"
AI reply: "还不能这样判断。可以换一种说法解释，再举一个例子，看看能否说明观点之间的联系。"
A source chip "本页 · 第 3 段".
At the BOTTOM OF THE CHAT PANE ONLY, a real compact message composer with placeholder "继续追问…" and blue send-arrow button. It is not a full-width application footer. Put one quiet row just above it "围绕本章继续探索" if space allows.
At the extreme right near the middle-upper edge of the contextual rail, show one small AI spark icon with a discreet blue dot, not an obnoxious badge; it is the entry to chapter organization status. Do not reveal a second panel or overlay.
No "本章已读完", no "我来讲讲", no "开始练习" button in this screenshot. Source text and chat must feel readable, calm and useful, not like a dense productivity dashboard.
```

## AI 章节整理与自动入册

实际图像参考：本轮 01-reading-chat.png 的原始生成文件。

```text
Use case: ui-mockup. Create one realistic, production-quality, simplified Chinese reading application screenshot. Continue the visual language of the attached user-selected Vibe Reading reference: white book surface, soft light-gray work area, clean cobalt-blue actions, restrained source-linked highlights, fine dividers, clear Chinese serif reading prose and sans-serif UI. But change its INFORMATION ARCHITECTURE according to the user's corrections below.
Target dimensions 1487 x 1058 landscape, tablet-friendly interaction, edge-to-edge app UI without a tablet device, stylus object, hands, bezel, browser/OS chrome or perspective. This is a landscape pen-capable app exploration, not a final platform commitment.
MOST IMPORTANT CHANGE: REMOVE THE ENTIRE BOTTOM BAR FROM THE REFERENCE. No "本章已读完", no "我来讲讲", no chapter-completion strip, no forced practice action in the reading surface. Reading content extends naturally to the bottom. Practice lives in a DIFFERENT WORKBOOK DESTINATION.
New shared top toolbar ~64px: Vibe Reading wordmark and modest book icon; navigation "书库", "阅读", "练习册"; current book "学习的方式"; typography and a small pen tool control. Use native-looking icons and ample touch targets, not a row of tiny cryptic tools.
The book reader still favors a broad document on the left and contextual help on the right. One primary task per screenshot. Avoid dashboard tiles, tutorial banners, giant cards, nested cards, excessive shadows, purple gradients, floating modals and decorative artwork.
Typography: readable UI 16–18px reference scale and serif Chinese reading prose about 24–26px reference scale; comfortable 1.65 line height and ~28–35 Chinese glyphs per reading line. Two families maximum. Correct simplified Chinese.
Confirmed revised product requirements:
1. A passage explanation opens a conversational exploration thread, with source excerpt pinned at top, multi-turn follow-ups, a real message composer and citations back to the current book. Closing chat preserves reading position and the thread.
2. At a chapter boundary AI organizes ALL chapter marks into a chapter structure, optionally supplements important UNMARKED points grounded in the whole chapter. Right-edge AI icon gives a discreet status hint; no interruption. Once finished the structure becomes a draft automatically stored in the separate workbook. AI-supplemented nodes are visually labeled differently from user marks, every node has a source, the user can adjust it. The current example has 6 user marks and 2 AI-added points. Do NOT write the user's complete answer for them.
3. Imported files are automatically detected and logically divided into chapters, while preserving the original document. Chapter navigation must be visible and plausible, e.g. a "目录" control and "第三章 / 共 12 章". Avoid exposing parsing implementation details in the product UI. Manual boundary correction exists off-screen.
4. Reading and output practice are separate destinations. Absolutely no footer completion/lecture CTA in reader. Workbook uses whole-chapter explanation practice.
5. Pen support is real in the design: handwritten annotations on book pages and a writable practice canvas. Pen-writing and text-selection modes should be distinguishable, readable handwriting, undo/eraser available when writing. Existing ink anchors to source and does not cover prose. No keyboard-only output limitation.
The learning activity is named "讲解练习" inside "练习册". It supports explaining in one's own words with or without a chapter outline. No quiz grades, percent scores, pass/fail badge, timed test, streak, or AI answer-writing button.
Original illustrative final-page prose from the full chapter:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
Book title "学习的方式", chapter "理解与记忆". Source labels can refer to visible paragraphs as "本页 · 第 3 段". Use these original paragraphs as book text, not textbook diagrams or medical content from MarginNote.
Current date 2026-11-09 Asia/Shanghai; no date or clock needs to be visible. The source is a style reference ONLY: its old bottom action bar and in-reader output flow are explicitly superseded.
SCREEN NAME: Chapter Structure Prepared Quietly.
The attached image is the revised reading/chat screen from this same round. Preserve its top navigation, chapter navigation, white book area, readable body and absence of any bottom completion bar. "阅读" remains selected. Replace only its conversation panel with the chapter organization panel. No chat composer in this state. No simultaneous second panel or modal.
The user has tapped the small AI icon after a background chapter-organization task completed. The right pane may be ~520px wide for legibility; the left remains the majority of the viewport and retains original book paragraphs and one small pen annotation. Show the AI icon at the outer right with a quiet completed dot.
Panel header "章节整理", close X, chapter context "第三章 · 理解与记忆".
Small success line with check icon "已加入练习册" and a quiet blue action "查看练习册". This is AUTOMATIC DRAFT STORAGE after organization; do not use an Add/Save button requiring another confirmation.
Under a hairline: a labeled toggle "补充本章重要节点" shown ON for this example; small helper "补充内容均附本章出处". This setting has been enabled for this example, not forced globally.
Then a compact summary "6 条标记 · 2 个补充要点" and label "AI 整理 · 可调整".
Main panel content is a SIMPLE VERTICAL CHAPTER TREE / OUTLINE, with thin light connector lines and indentation; not a complex freeform graph. Three topic headings and all eight concise child nodes, readable at ~17px. Avoid nested cards around groups; use whitespace and light tree guides.
Topic "理解的边界":
- "熟悉不等于理解" with tiny yellow source tag "我的标记" and small "第 1 段 ↗"
- "解释为什么成立" with "我的标记", "第 2 段 ↗"
- "说明适用情境" with a distinct pale-blue "AI 补充" tag, "第 2 段 ↗"
Topic "联系与例子":
- "说清观点的联系" with "我的标记", "第 3 段 ↗"
- "用例子检查理解" with "我的标记", "第 3 段 ↗"
Topic "回查与修订":
- "讲不清时回原文" with "我的标记", "第 4 段 ↗"
- "重新组织讲述" with "我的标记", "第 5 段 ↗"
- "保留未解的问题" with pale-blue "AI 补充", "第 4 段 ↗".
Use short labels and flexible row height so all eight nodes fit naturally without tiny text. Each has a small source-link affordance; show just one unobtrusive edit icon on hover-like selected row, not an intimidating full editor toolbar. AI-added nodes must be visibly distinguishable from user marks.
No complete example answer, no practice textbox, no "我来讲讲" or forced "开始练习" CTA in reading. At the end of the tree one quiet line "稍后可在练习册中继续完善". Keep the rest of the screen calm and source-focused.
```

## 独立练习册与手写讲解

实际图像参考：本轮 01-reading-chat.png 的原始生成文件。

```text
Use case: ui-mockup. Create one realistic, production-quality, simplified Chinese reading application screenshot. Continue the visual language of the attached user-selected Vibe Reading reference: white book surface, soft light-gray work area, clean cobalt-blue actions, restrained source-linked highlights, fine dividers, clear Chinese serif reading prose and sans-serif UI. But change its INFORMATION ARCHITECTURE according to the user's corrections below.
Target dimensions 1487 x 1058 landscape, tablet-friendly interaction, edge-to-edge app UI without a tablet device, stylus object, hands, bezel, browser/OS chrome or perspective. This is a landscape pen-capable app exploration, not a final platform commitment.
MOST IMPORTANT CHANGE: REMOVE THE ENTIRE BOTTOM BAR FROM THE REFERENCE. No "本章已读完", no "我来讲讲", no chapter-completion strip, no forced practice action in the reading surface. Reading content extends naturally to the bottom. Practice lives in a DIFFERENT WORKBOOK DESTINATION.
New shared top toolbar ~64px: Vibe Reading wordmark and modest book icon; navigation "书库", "阅读", "练习册"; current book "学习的方式"; typography and a small pen tool control. Use native-looking icons and ample touch targets, not a row of tiny cryptic tools.
The book reader still favors a broad document on the left and contextual help on the right. One primary task per screenshot. Avoid dashboard tiles, tutorial banners, giant cards, nested cards, excessive shadows, purple gradients, floating modals and decorative artwork.
Typography: readable UI 16–18px reference scale and serif Chinese reading prose about 24–26px reference scale; comfortable 1.65 line height and ~28–35 Chinese glyphs per reading line. Two families maximum. Correct simplified Chinese.
Confirmed revised product requirements:
1. A passage explanation opens a conversational exploration thread, with source excerpt pinned at top, multi-turn follow-ups, a real message composer and citations back to the current book. Closing chat preserves reading position and the thread.
2. At a chapter boundary AI organizes ALL chapter marks into a chapter structure, optionally supplements important UNMARKED points grounded in the whole chapter. Right-edge AI icon gives a discreet status hint; no interruption. Once finished the structure becomes a draft automatically stored in the separate workbook. AI-supplemented nodes are visually labeled differently from user marks, every node has a source, the user can adjust it. The current example has 6 user marks and 2 AI-added points. Do NOT write the user's complete answer for them.
3. Imported files are automatically detected and logically divided into chapters, while preserving the original document. Chapter navigation must be visible and plausible, e.g. a "目录" control and "第三章 / 共 12 章". Avoid exposing parsing implementation details in the product UI. Manual boundary correction exists off-screen.
4. Reading and output practice are separate destinations. Absolutely no footer completion/lecture CTA in reader. Workbook uses whole-chapter explanation practice.
5. Pen support is real in the design: handwritten annotations on book pages and a writable practice canvas. Pen-writing and text-selection modes should be distinguishable, readable handwriting, undo/eraser available when writing. Existing ink anchors to source and does not cover prose. No keyboard-only output limitation.
The learning activity is named "讲解练习" inside "练习册". It supports explaining in one's own words with or without a chapter outline. No quiz grades, percent scores, pass/fail badge, timed test, streak, or AI answer-writing button.
Original illustrative final-page prose from the full chapter:
"熟悉一个概念，并不意味着我们能够解释它。读完一章之后，试着合上书，用自己的话讲清主要观点，才会发现哪些地方仍然模糊。"
"解释需要把零散的知识重新组织起来。我们不仅要说出结论，还要说明它为什么成立，与其他观点怎样联系，又适用于什么情境。"
"理解不仅是记住结论，更是说清结论之间的联系。一个贴近生活的例子，往往能够帮助我们检查这些联系是否牢靠。"
"如果讲述停在某个地方，可以回到原文寻找依据。把不清楚的问题标记下来，比急着记住一个标准答案更有助于继续思考。"
"这一章的阅读到这里结束。你可以回看自己的标记，整理讲述的顺序，再向一个没有读过本章的人解释你的理解。"
Book title "学习的方式", chapter "理解与记忆". Source labels can refer to visible paragraphs as "本页 · 第 3 段". Use these original paragraphs as book text, not textbook diagrams or medical content from MarginNote.
Current date 2026-11-09 Asia/Shanghai; no date or clock needs to be visible. The source is a style reference ONLY: its old bottom action bar and in-reader output flow are explicitly superseded.
SCREEN NAME: Independent Workbook with Handwritten Explanation.
This screenshot is NOT the book reader. It is the SEPARATE "练习册" destination. The attached reading/chat image supplies the design system, toolbar style, palette and typography only. Do not reproduce its original book prose, its conversation panel or its chapter-end state.
Top global toolbar uses the same Vibe Reading logo, "书库", "阅读", "练习册" navigation. "练习册" is visibly selected in restrained cobalt blue; "阅读" is inactive. Book context 学习的方式 remains accessible.
Below the toolbar use a generous full workspace: a broad writable area ~950px on the left and a narrow chapter-outline helper ~450px on the right, separated by one fine line. No permanent left file sidebar, no distracting dashboard, no forced quiz.
Main area header near x60 y110: small breadcrumb "学习的方式 / 第三章", large calm title "讲解练习", context "理解与记忆".
At the top right of the main area's header, one modest cobalt primary button "查看反馈" with nearby small saved-state text "草稿已保存". These are inside the WORKBOOK, not a bottom app-wide bar. A quiet "回到阅读" link is available in the heading area.
Below title, one plain task prompt:
"试着讲给没读过这一章的人听：主要观点是什么，它们如何联系？可以举一个自己的例子。"
A small mode switch "手写 | 键盘", 手写 selected. A compact pen toolbar just above the writing surface: pen, highlighter, eraser, undo, plus a blue ink swatch. Tools should be clearly distinguishable and not exceed five items.
Large WHITE writable canvas with a very faint neutral horizontal baseline texture and comfortable margins. It occupies the majority of the viewport height, not a small text input. Put authentic hand-drawn BLUE INK text on the canvas, slightly irregular pen pressure and line alignment, reading:
"熟悉 ≠ 理解"
"理解：能解释是什么，也能说明为什么。"
"讲述 → 发现模糊 → 回到原文 → 重新解释"
"我的例子：读过一个方法，还要说清什么时候用。"
The handwriting should unmistakably be the USER'S draft. Add a hand-drawn curved connecting arrow and a small underline, keep much of the canvas blank for further writing. No generated essay, no AI answer label, no correct-answer reveal.
At a quiet lower corner of the canvas, a small link "查看识别文字" lets the user check handwriting interpretation. Do not replace raw handwriting with typed text.
Right supporting panel header "章节提纲", with a simple "收起提纲" control. Small source context "6 条标记 · 2 个补充要点", and "AI 整理" label.
Use a concise readable tree/outline grouped under "理解的边界", "联系与例子", "回查与修订". Show brief node labels only, such as 熟悉不等于理解, 解释为什么成立, 说明适用情境, 说清观点联系, 用例子检查, 回原文找依据, 重新组织讲述, 保留未解问题. Yellow "我的标记" and pale-blue "AI 补充" tags distinguish origins, with small source-link icons. The two AI-added nodes are 说明适用情境 and 保留未解问题. Do not write a complete explanatory paragraph inside the outline.
The outline is a guide that can be hidden for independent recall. Main focus remains the large pen-writing canvas. No scores, badges, exam timers, voice microphone, streaks, or bottom completion bar. Elegant, highly usable native tablet workspace, closely matching the approved visual direction while visibly establishing a separate practice destination.
```
