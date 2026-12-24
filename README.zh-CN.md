<p align="center"><img src="Resources/PeekatIcon.png" width="120" alt="PeekatShot 应用图标"></p>

<h1 align="center">PeekatShot</h1>
<p align="center">截下来、贴起来、读出来，让屏幕上的内容随手可用。</p>
<p align="center"><a href="README.md">English</a> · <strong>简体中文</strong> · <a href="https://peekatshot.larrybiu.com">官方网站</a> · <a href="https://github.com/larryyssssssss/PeekatShot/releases">版本下载</a></p>

PeekatShot 是一款 macOS 原生截图工具，把截图、标注、贴图、文字识别、翻译和 AI 提问放在一起，方便你在工作中直接处理屏幕内容。支持 macOS 14 及以上，提供简体中文和英文界面。

> 以下为实体 Mac 上运行 PeekatShot 的界面截图，使用演示内容。

## 截图与标注

![PeekatShot 实际框选和截屏工具栏](docs/images/region.webp)

框选区域，也可以吸附窗口或界面元素，选好后继续微调。使用形状、文字、箭头、荧光笔和隐私打码处理画面，再复制或保存。当前运行期间可以复用上一次选区，也可以直接将快速预览拖到其他应用。

![在标注窗口给标题画框、加箭头并遮盖示例邮箱](docs/images/annotate.webp)

首次安装当前构建后，按 Control + Shift + 4 开始截屏。你可以在「偏好设置 → 快捷键」修改。

保存图片时，可以展开「导出选项」设置像素尺寸和文件大小上限。宽高默认按原图比例联动，解锁后可分别填写。文件大小可限制在 256 KB、1 MB 或自定义上限，保存前可查看结果。

遇到长页面时可以滚动截图，并检查拼接处；需要展示动态过程时，可以录制选区并导出 MP4 或 GIF。

## 贴在桌面上参考

![带蓝色边框的置顶贴图，右下角有划词、翻译、标注工具](docs/images/pin.webp)

把截图、文字便签或颜色卡片置顶。拖四角内侧等比缩放，拖角外自由旋转。鼠标移到贴图上方时，下方工具条会显示划词、翻译、标注和「关闭贴图」。

## 识字、翻译与 AI 提问

![PeekatShot OCR 校对窗口显示从示例页面识别出的文字](docs/images/ocr.webp)

- **文字识别**：从图片提取文字，在原图旁边查看和校对。
- **截图翻译**：安装相应语言后可使用 Apple 本地翻译，也可以配置云端服务；支持单词查询和发音。
- **AI 提问**：将截图和问题发送给所选服务商，并结合上下文继续追问。

<p><img src="docs/images/translate.webp" width="560" alt="Apple 本地翻译窗口，显示英文原文与简体中文译文"></p>

<p><img src="docs/images/ask-ai.webp" width="430" alt="附有截图的 AI 提问窗口，显示首次使用时的模型配置入口"></p>

配置云端翻译后，原文可能发送给所选服务商；AI 对话会向所选服务商发送会话上下文及最多三张近期图片。Google 查词在主动点击时发送文字。

## 找回、整理与再利用

![在多图拼接窗口中横向排列两张截图](docs/images/collage.webp)

在最近截图中找回内容，导入图片，把多张截图合成拼图，或添加边框和水印。也可选择保留可编辑工程，方便日后继续调整。隐私打码支持检测可能的敏感内容，并逐处复核或手动补框；**分享前请检查结果**，自动识别可能漏掉内容。

![在截图美化工作室中为示例截图添加深色外框](docs/images/beautify.webp)

开启无痕模式后，截图不会自动存入历史，AI 会话在内存中处理。该模式不影响剪贴板、主动保存或拖出的文件、录屏文件、其他应用及云服务。

## 开始使用

前往 [版本下载](https://github.com/larryyssssssss/PeekatShot/releases) 查看可用的 macOS 安装包。截图相关功能需要屏幕录制和辅助功能权限。应用首次启动时跟随系统语言，也可以在设置中切换。

## 开源协议与品牌

版权所有 © 2026 larryyssssssss

PeekatShot 源码采用 [GNU 通用公共许可证第 3 版](LICENSE)（仅限此版本，`GPL-3.0-only`）。你可以使用、修改和分发代码，包括商业用途。分发二进制程序时，请按 GPL 要求提供对应源码。软件不提供担保。

PeekatShot 名称、标志和猫鼬原画适用[品牌使用说明](BRAND.md)。衍生版本可以替换为自己的图标。菜单栏图标绘制代码仍按 GPL 授权。

[v1.1.9](https://github.com/larryyssssssss/PeekatShot/blob/v1.1.9/LICENSE) 及此前发布的版本仍适用 MIT 许可。
