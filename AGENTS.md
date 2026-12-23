# PeekatShot 功能档案

- 所有页面优先用 `scripts/native_guide.sh` 打开独立原生手册，运行 `scripts/native_guide.sh --verify` 验证原生交互。仅手册构建启用 NATIVE_GUIDE，复用正式组件，严禁连接正式的截屏、历史、剪贴板或外部服务。说明与历史统一来自 docs/features.js，改控件时同步核对 nativeCatalog、nativePurposes、GuidePages.swift、NativeGuide.swift 和 scripts/guide_sources.py 的按钮映射并重新构建。手册在 build/native-guide/package 中为正式源码副本接入事件和演示数据，禁止直接改生成目录。完整网页目录见 [docs/guide.html](docs/guide.html)。直接用 ego lite 打开，无需构建。档案与应用代码一起维护，勿按版本复制整份文档。
- 改页面、菜单、按钮、快捷键、默认值、权限、数据去向或处理逻辑时，同步更新 [docs/features.js](docs/features.js) 的当前说明和 [docs/guide.js](docs/guide.js) 的交互。新页面登记到 groups。复用同一动作时共用数据，改名时迁移历史键。
- 先核对原生操作和源码。记录使用场景、入口、步骤、结果、实现、限制与源码定位。历史写入 changes，按新到旧排列，保留旧描述、替代内容、原因与版本或提交证据。删除控件保留可查看的下线记录，移除可执行入口。未发布内容写工作区，发布时核实标签再改。没有证据不补写。
- 验收时运行 node --check docs/features.js 和 node --check docs/guide.js，再用 ego lite 试改动路径、左侧查找、右侧当前说明与历史对照。检查图片与窄窗口。区分原生实测、源码核对和原型模拟，记录未验部分。演示只用虚构样例，勿请求真密钥、读写真实剪贴板、上传内容或操作系统权限。

- 原生功能手册以页面和完整操作为单位。主要功能在 GuidePlayback.swift 和 GuideWorkflows.swift 编排，颜色、尺寸等选项合并进操作演示，保留可搜索的独立说明。每段演示应展示入口、操作、结果和循环复位。改动后运行 `scripts/native_guide.sh --tours`，复核手动接管、原生按钮位置与画布结果。
