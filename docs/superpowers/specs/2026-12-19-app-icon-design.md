# Vibe Reading 的 iPad 主屏幕图标

| 默认 · iPad 读回 | 深色预览 | 透明外观示例 | 着色示例 |
| --- | --- | --- | --- |
| ![白猫读书](../../design/2026-12-20/app-icon/ipad.png) | ![深色](../../design/2026-12-20/app-icon/dark.png) | ![透明深色](../../design/2026-12-20/app-icon/clear.png) | ![绿色着色](../../design/2026-12-20/app-icon/tinted.png) |

[查看 iPad 返回的大图](../../design/2026-12-20/app-icon/ipad-large.png) · [Icon Composer 源文件](../../../ios/AppIcon.icon) · [绘制记录与提示词](../../design/2026-12-20/app-icon/prompts.md)

## 白猫读书

2026-12-20，机主选中[背景对比](../../design/2026-12-20/app-icon/comparison/README.md)的第二款。定稿把纯白调成带一点冷灰蓝的近白色，衬出猫耳之间的暖白绒毛。保留猫从书后抬起眼睛的表情，在耳缘、额头和爪子上加细绒，眼睛留一小点柔光。

[初版](../../design/2026-12-20/app-icon/comparison/before.png)的黄色燕尾靠近底边，从封面伸出来，容易看成布标。现在把书签收窄，夹在右爪和书脊之间的两层纸页里，沿着蓝色书封上沿自然垂下。缩小到 76 像素仍能看清书签的起点和两只眼睛。阅读页的[标记用色](../../design/2026-12-16/ipad-reader-p1/aurora.png)不变。

## 外观与工程

- 默认背景使用不透明的灰蓝白实色 `#EDF2F5`，深色外观沿用藏蓝 `#04224D` 至 `#025782`。两种背景均由 [icon.json](../../../ios/AppIcon.icon/icon.json) 定义。[猫和书的前景](../../../ios/AppIcon.icon/Assets/Reading-Cat.png)只在主体外部留空，便于叠在实底上。前景关闭玻璃、镜面反光与半透明效果，系统负责外框裁切。切换系统的透明或着色样式时，外观由系统渲染。
- 原始前景 1254 × 1254 像素，缩放系数 0.862，向右 2 点、向上 17 点。保留耳尖上方约 14% 的留白，书封铺满两侧和底边。换图后复核耳尖、爪子和书签在小尺寸下的轮廓。
- [工程定义](../../../ios/project.yml)按单个文件引入 `AppIcon.icon`。按[本地运行](../../../README.md#本地运行)生成工程并构建。检查 `CFBundleIcons~ipad` 指向 `AppIcon`，确认 `Assets.car` 内的默认、深色和可着色 iPad 主图均为 1024 × 1024，且 `Opaque` 为真。
- 安装后使用 `xcrun devicectl device info appIcon` 读回图像并目视检查。白色网格图标也可能返回 `Is Placeholder - false`，仅凭这个字段无法确认更新。

上表第一张来自 iPad Air 11 英寸（M3）的图标接口，尺寸为 152 × 152 像素，放大图为 528 × 528 像素。其余三张与[默认外观预览](../../design/2026-12-20/app-icon/default.png)由 Icon Composer 导出。未更改平板的系统外观。
