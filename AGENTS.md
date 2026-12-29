# PeekatShot 功能档案

- 检查网页交互原型时，在 ego lite 中为任务建立独立 Space，复用该 Space 做后续检查，不切换用户的标签页、窗口或桌面。原生手册与会弹窗的测试在隔离的 macOS 环境执行，发布时使用 GitHub Actions 的原生验收任务。本机后台只做不会争用焦点、指针或键盘的检查，除非用户明确要求在本机展示。

- 每次按本次功能改动确定手册范围。只更新并验收受影响的条目、演示和直接依赖该行为的入口。纯内部重构在操作、结果、默认值和限制均无变化时跳过手册更新。全量验收用于发布前、改动影响全册的共享机制或用户明确要求时。
- 用 `scripts/native_guide.sh` 打开独立原生手册。原生页面验收用 `scripts/native_guide.sh --verify --pages ocr,table`，将示例中的 ID 换成受影响的页面（见 `GuidePages.swift` 的 `Book.groups`）。显式使用 `--verify --all` 才逐页巡检。仅手册构建启用 NATIVE_GUIDE，复用正式组件，严禁连接正式的截屏、历史、剪贴板或外部服务。变更涉及控件映射时，只核对其在 nativeCatalog、nativePurposes、GuidePages.swift、NativeGuide.swift 和 scripts/guide_sources.py 中实际使用的映射。手册在 build/native-guide/package 中为正式源码副本接入事件和演示数据，禁止直接改生成目录。网页目录见 [docs/guide.html](docs/guide.html)。直接用 ego lite 打开，无需构建。档案与应用代码一起维护，勿按版本复制整份文档。
- 改页面、菜单、按钮、快捷键、默认值、权限、数据去向或处理逻辑时，在 [docs/features.js](docs/features.js) 同步受影响的当前说明，网页交互有变化时再改 [docs/guide.js](docs/guide.js)。新页面登记到 groups。复用同一动作时共用数据，改名时迁移历史键。
- 先核对原生操作和源码。记录使用场景、入口、步骤、结果、实现、限制与源码定位。历史写入 changes，按新到旧排列，保留旧描述、替代内容、原因与版本或提交证据。删除控件保留可查看的下线记录，移除可执行入口。未发布内容写工作区，发布时核实标签再改。没有证据不补写。
- 网页手册有改动时，对改过的 JavaScript 文件运行 `node --check`，再用 ego lite 验证受影响的路径、查找、当前说明及历史。改动涉及图片或布局时检查相关图片及窄窗口。区分原生实测、源码核对和原型模拟，记录未验部分。演示只用虚构样例，勿请求真密钥、读写真实剪贴板、上传内容或操作系统权限。

- 原生功能手册以页面和完整操作为单位。主要功能在 GuidePlayback.swift 和 GuideWorkflows.swift 编排，颜色、尺寸等选项合并进操作演示，保留可搜索的独立说明。每段演示应展示入口、操作、结果和循环复位。演示有变化时用 `scripts/native_guide.sh --tours --pages ocr,table` 验证受影响页面的演示与结果。改动影响手动接管、循环或跨页播放规则时，用 `--tours --all` 验证共享播放行为。
