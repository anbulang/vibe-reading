# 整词拖选与字符精调 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 修复第 2 章验收中从词中落笔、拖动后首词突然只剩后半段的问题。按用户决定，两端选整词，拖柄精调字符。

**Architecture:** 在现有选文控制器区分初次拖选与拖柄调整。原文位置按同页 UTF-16 范围计算，沿用高亮、存卡、解释与恢复路径。

**Tech Stack:** Swift 6、UIKit、PDFKit、XCTest。

**Spec:** [第一阶段选文和卡片](../specs/2026-12-15-ipad-reader-prototype-design.md#选文和卡片)

## Global Constraints

仅用已配对 iPad，系统最低 iPadOS 18。自动化使用自制 PDF，与个人书库隔离。保留菜单、停笔滑选、跨页保护与松笔默认标黄。禁止改写历史卡片或个人 PDF。

## Review Focus

- 词中开始拖动时首词始终完整。
- 反向、跨行、回拉时按原文顺序确定两端。
- 抬笔的最后一次位移计入拖选，滑向菜单不扩大范围。
- 拖柄只调整相应一端，保留新卡身份和颜色。
- 重选旧标记、越页和取消不意外改卡。

---

### Task 1: 第 2 章 B1 选区跳动

- [x] 在 [SelectionControllerTests.swift](../../../ios/VibeReadingTests/SelectionControllerTests.swift) 用自制页从 window 中间拖向 moves 中间，在 iPad 复现选区残缺。补测反向、回拉、跨行、抬笔、两端精调、旧卡与取消。
- [x] 修改 [SelectionController.swift](../../../ios/VibeReading/Reader/SelectionController.swift)，固定起始词，按末词求范围，精调继续走字符选取。复跑上述用例及菜单、越界测试。
- [x] 复核停笔出菜单之后沿正文续拖、手指长按旧卡后轻微移动、拖柄直接落在上一次点词的位置。按复测结果在 [PencilChoiceState.swift](../../../ios/VibeReading/Reader/PencilChoiceState.swift) 和选文控制器共用手势判定，保留滑入按钮和滑出取消的语义。
- [x] 按[真机命令](../../../README.md#本地运行)跑全量回归。本轮测试宿主使用 `-vr-fixture fresh`，关闭截图和录制，个人书库只取校验值做升级对比。
- [x] 用正常签名调试包覆盖安装，在[现场记录](../../../PROJECT_STATUS.md#2026-12-19-第-2-章真机验收)分列自动化和实笔结果。

**2026-12-19 13:53 复核。** iPad 真机 96 项单元与集成测试通过，7 项界面用例分批通过。实笔确认首尾整词不跳，两端都能调到字符，一次拖选只新增一张卡。复测结束已装回正常阅读版，阅读位置、原有卡片与笔迹校验一致。

草稿和追问首次自动化检查各出现一次失败。补了输入框、发送状态断言，保留原有重开、问答和同卡验证。复测通过，原因未确认，见[分批验证记录](../../../PROJECT_STATUS.md#验证与限制)。
