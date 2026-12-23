# PeekatShot — Native macOS Screenshot, Pin, Redact, Translate & AI Vision Tool

<p align="center">
  <img src="Resources/PeekatIcon.png" width="128" height="128" alt="PeekatShot Icon" />
</p>

<p align="center">
  <strong>Capture smarter. Pin, redact, translate, and ask AI in one glance.</strong><br/>
  100% Native Swift / AppKit / SwiftUI for macOS 14+ · English &amp; 简体中文（Auto-follows System Language）
</p>

<p align="center">
  <a href="https://peekatshot.larrybiu.com">Website &amp; Docs</a> ·
  <a href="https://github.com/larryyssssssss/PeekatShot/releases/latest/download/PeekatShot-latest-macOS.dmg">Download Latest DMG</a> ·
  <a href="https://github.com/larryyssssssss/PeekatShot/releases">All Releases</a> ·
  <a href="#中文说明与本地开发调试">中文说明与开发调试</a>
</p>

---

## Core Features

- **Pixel-Perfect Capture & Element Snapping**: Built on `ScreenCaptureKit` & `Accessibility` for multi-display Retina capture, window/UI-control snapping, `Space` lock, `⌥ + Arrow` 1px nudge, `Enter` instant copy, `Esc` exit, and 5-second bottom-left Quick Access preview.
- **Floating Pinned Windows**: Pin images, text notes, and `#HEX` color cards above all windows with 8-way resize, scroll zoom (10%–800%), opacity control, rotation/flip, and re-annotation.
- **Zero-Information Irreversible Privacy Redaction (`I(X;Y) = 0`)**: Auto-detects 11 sensitive categories (phone, Chinese name/address, email, ID, bank card, license plate, IPv4, API keys/tokens, Base URLs, passwords) + custom keywords. Overwrites interior pixels with randomized micro-tiles immune to AI mosaic recovery tools (Astra / Depix).
- **Dual-Engine Translation**: Apple on-device offline translation (~80ms, free on macOS 15+) + 3-slot cloud failover queue, inline word lookup, pronunciation, and smart paragraph reflow.
- **Multimodal AI Q&A Floating Window**: Ask AI directly from any screenshot with auto pure-text detection to save tokens, configurable reasoning effort, 3-min auto-hide, 5-min session continuation, and local session history sidebar.
- **Offline OCR Studio, Smart Highlighter, Scrolling Capture, Recording & Beautify**: Apple Vision offline OCR with dual-pane comparison & table export, editable QR codes, smart text-line snapping highlighter with same-color drag-resize, scrolling capture, MP4/GIF region recording, and studio beautify with glass frames & text/Logo watermarks.
- **Bilingual, Native & Privacy-First**: Follows your macOS system language on first launch (English default, Simplified Chinese built-in, switchable anytime in Settings), zero telemetry, local-only API keys, and built-in GitHub Releases update checker.

---

## Installation

### Download DMG (Recommended)
1. Download the latest installer: [**PeekatShot-latest-macOS.dmg**](https://github.com/larryyssssssss/PeekatShot/releases/latest/download/PeekatShot-latest-macOS.dmg) (auto-built by GitHub Actions on every release tag).
2. Drag **PeekatShot.app** into **Applications**.
3. If macOS Gatekeeper warns about an unnotarized open-source build on first launch, run once in Terminal:
   ```bash
   xattr -cr /Applications/PeekatShot.app
   ```
4. Launch **PeekatShot** and drag the app icon from the Onboarding window straight into **System Settings → Screen Recording / Accessibility**.

---

## 中文说明与本地开发调试

**PeekatShot**（源自 `Peek at` + `Meerkat` 放哨猫鼬 + `Shot`）是一款 100% 原生 Swift 开发的 macOS 14+ 全能截图、置顶贴图、零残留隐私打码、离线 OCR、本地+云端双引擎翻译、多模态 AI 识图提问、滚动长截图、区域录屏与美化水印工具。

### 截图与编辑快捷操作

| 场景 | 操作 |
|---|---|
| 复用上次选区 | 开始截屏后、框选前按 V。只在当前运行期间记忆同一屏幕和缩放下的选区。 |
| 只复制文字 | 框选后按 ⇧O。按 O 打开校对窗口。 |
| 复核打码 | X 扫描，Tab 或 ⇧Tab 逐处检查，6 补框，P 预览，Esc 退出预览，回车复制。自动识别可能漏检。 |
| 长截图 | L，选择向上或向下。失配时回到有重叠的位置，手动续接，检查接缝。 |
| 最近截图 | 从菜单打开，或在偏好设置中自行绑定快捷键。左右选择，回车贴图，⌘C 复制。 |
| 拼图 | 截图历史中 ⌘ / ⇧ 多选，或从菜单打开连续截图与拼图。 |
| 导入 | 从菜单打开文件或剪贴板图片，也可用 Finder 的打开方式。拖动标注，双击改字，Delete 删除，按住 ⌥ 叠画。 |
| 立即拖出 | 拖动左下角缩略图。文件写完前通过 macOS 文件承诺或 PNG 数据交付，取决于目标应用支持。 |

**无痕模式** 在菜单栏开启，退出应用后重置。无痕截图不自动存入历史，AI 会话在内存中处理。剪贴板、主动保存或拖出、录屏文件、外部应用和云服务不受此设置控制。切换模式不会删除之前的历史。

**保留可编辑工程** 默认关闭，开启后新标注可在截图历史中继续编辑。工程与 PNG 同目录，随应用内历史删除。最后一次马赛克及之前的标注固化为底图，之后的标注可移动或删除。不要用普通色块遮盖隐私。旧 PNG 和纯底图只能新增标注。再次编辑会生成新副本，原历史仍保留。

### 环境要求
- **macOS 14.0+**（推荐 macOS 15+ 以体验 Apple 原生端侧离线翻译）
- **Xcode 15+ / Swift 5.9+**（需安装完整 Xcode，确保 `xcrun --sdk macosx --show-sdk-path` 可解析正式 SDK）

### 本地初始化、编译与调试指南

```bash
# 1. 克隆仓库
git clone https://github.com/larryyssssssss/PeekatShot.git
cd PeekatShot

# 2. 设置 macOS SDK 环境变量并运行全部单元测试
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
swift test

# 3. 编译 Release 应用包（自动从 Resources/PeekatIcon.png 生成 .icns 并完成签名）
./scripts/build_app.sh

# 4. 本地安装并启动调试
rm -rf /Applications/PeekatShot.app
cp -R build/PeekatShot.app /Applications/PeekatShot.app
open -a /Applications/PeekatShot.app

# 5. （可选）打包可分发 DMG 安装镜像（同时产出带版本号与 latest 两份 DMG）
./scripts/build_dmg.sh 1.0.0
```

> **开发调试提示**：
> - `scripts/build_app.sh` 会优先查找本机钥匙串中的 `Apple Development` 证书签名（避免每次重编译丢失屏幕录制 / 辅助功能权限）；若本机无证书则自动回退为本地 ad-hoc 签名（`-`）。
> - 所有用户偏好与 API Key 均存储在本地 `UserDefaults`（`com.snappin.app`），绝不写入代码目录。
> - 如需本地预览官网，在项目根目录执行 `python3 -m http.server 8080 --directory website` 后访问 `http://127.0.0.1:8080`。

### 自动发版与官网同步流程
仓库已内置 `.github/workflows/release.yml`：
```bash
git tag v1.1.0 && git push origin v1.1.0
```
推送标签后，GitHub Actions 会自动在 `macos-15` 环境跑完单测、编译并发布新版 `PeekatShot-<version>-macOS.dmg`、`PeekatShot-latest-macOS.dmg` 和 `SHA256SUMS.txt` 到 GitHub Releases；官网首页自动读取最新版本号，下载按钮与 App 菜单栏「检查更新」同步指向最新安装包。

### 项目结构

```text
PeekatShot/
├── .github/workflows/release.yml   # Tag 触发自动测试、打包 DMG 与发布 GitHub Release
├── Package.swift                   # Swift Package 清单（SnapPin + SnapPinCore + Tests）
├── Resources/PeekatIcon.png        # 1024px 透明圆角 macOS 3D 猫鼬应用图标源文件
├── Sources/
│   ├── SnapPinCore/                # 无 UI 核心算法层（L10n 多语言、隐私检测、OCR 排版、智能吸附、美化渲染）
│   └── SnapPin/
│       ├── Capture/                # 截屏遮罩、标注画布、滚动长截图、区域录屏
│       ├── Pin/                    # 置顶贴图浮窗管理
│       ├── Services/               # 屏幕抓取、权限、快捷键、OCR、翻译、AI 视觉对话、更新检查
│       └── UI/                     # 新手引导、设置中心、翻译/OCR/AI 对话/美化/隐私配置窗口
├── Tests/SnapPinCoreTests/         # 15 项核心算法、标注、水印与隐私检测单元测试
├── scripts/                        # build_app.sh / build_dmg.sh / generate_icon.swift
└── website/                        # CleanShot 风格中英双语产品官网（Cloudflare Pages 静态部署）
```

## License

MIT License — see [LICENSE](LICENSE).
