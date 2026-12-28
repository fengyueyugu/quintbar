# Changelog

All notable changes to QuintBar are documented in this file.

## [0.3.4](https://github.com/fengyueyugu/quintbar/releases/tag/v0.3.4) - 2026-12-28

- **修复「测试手势」窗口唤起层级、合盖误判与通用控制雷雳跨屏触控板接力**：
  - 修复 `Gestures/GestureController.swift` 中「测试手势」窗口缺少 `.moveToActiveSpace`、未确保 `.regular` 激活策略及可能被工作台主窗口在 `applicationDidBecomeActive` 时抢回前台遮挡的问题；点击「测试手势」现在始终在当前空间与当前显示器置顶激活，画布点击亦给出即时交互指引。
  - 修复 `Gestures/Capture/main.c` 在 MacBook 合盖外接显示器（`AppleClamshellState = Yes`）且未直连外接触控板时，仍将机身内建触控板误判为 `ready` 的问题，并监听 `IOPMrootDomain` 开合盖事件自动重枚举设备。
  - 在 `CrossScreen` 雷雳加密伴侣通道上新增零轮询跨屏触控板手势与 30 FPS 实时触点预览接力（`CrossScreenGestureRouting`）：当通过 macOS 通用控制使用主控端（如 Mac mini）的妙控板操作合盖/副屏被控端（如 MacBook）时，自动将手势动作与「测试手势」实时触点精准路由至当前光标所在的 Mac。

## [0.3.3](https://github.com/fengyueyugu/quintbar/releases/tag/v0.3.3) - 2026-12-28

- **修复触控板手势投递可靠性与静默失败问题**：
  - 将 `Gestures/GestureActions.swift` 快捷键投递从 `postToPid(pid)` 统一升级为与键盘回放一致的 `post(tap: .cghidEventTap)` 并打上共享标记 `ShortcutChord.syntheticMarker`（`KeyboardPlayback.marker` 复用同一常量），避免被自有 `KeyboardEventTap` 误改写，同时确保 Safari / Chrome / Electron 等应用完整接收标签页切换与关闭快捷键。
  - 在 `Gestures/GestureController.swift` 中收到 `ready` 后重置重试计数 `failures = 0`，避免长时间运行后累计瞬时退出导致永久停止监听。
  - 在「输入与手势 → 手势」页面直接展示实时识别状态（连接中 / 等待触控板 / 连接中断 / 已启用等）及 TipTap 提示文案，并在安全输入、前台为 QuintBar 自身、双击未配对到首击时输出明确的「最近触发」诊断反馈。
  - 补充 `Scripts/RecentTests/Input.swift` 回归断言，并修复两处过期的测试脚本依赖（`CrossScreen/Tests/UI/run.sh` 与 `Gestures/Tests/ClickLifecycle/Window/run.sh` 缺少 `Core/DesignSystem/GlassAppearance.swift`）。

## [0.3.2](https://github.com/fengyueyugu/quintbar/releases/tag/v0.3.2) - 2026-12-28

- **修复 macOS 26.x（如 Mac mini `26.7.3`）快捷工具四角黑色边框问题**：
  - 将快捷工具浮窗底层从 `NSGlassEffectView` 切换为跨 macOS 13–27 长期稳定的 `NSVisualEffectView(.behindWindow)`（深色 `.hudWindow` / 浅色 `.popover`）并显式匹配应用内深浅外观（解决系统浅色 + 应用深色混搭时的渲染差异）。
  - `Core/Compatibility/AppKitCompatibility.swift` 的 `roundedMaskImage(cornerRadius:)` 升级为多倍率（`@1x`/`@2x`/`@3x`）`CGContext` 9-slice 圆角遮罩；禁用 `window.hasShadow`（消除 WindowServer 矩形阴影缓冲残影），改为带透明留白与 `evenOdd` 镂空遮罩的自定义 CoreAnimation 柔和投影，确保圆角外边缘在任意 macOS 版本上完全透明且不压暗半透明玻璃内部。
  - 补充 `QuickTools` 无窗口阴影契约校验与 `empty-shadow-dark.png` 投影截图回归。

## [0.3.1](https://github.com/fengyueyugu/quintbar/releases/tag/v0.3.1) - 2026-12-28

- **快捷工具全面升级（Alfred 风格、Liquid Glass、拼音检索与智能排序）**：
  - 浮窗重塑为 **700 × 80 pt** 宽松单层样式（单行 **56 pt**、最多 **8** 行），占位水印改为 **27 pt `.light`** 低透明度文字（`0.28` alpha）；行内新增命中字符高亮、右侧轻量分类标签与快捷键胶囊（`↩` / `⌘2`–`⌘8`），底部提示栏随选中项动态变化。
  - 通过 `Core/Compatibility/AppKitCompatibility.swift` 封装浮窗玻璃材质：macOS 26+ 使用原生半透明 `NSGlassEffectView(.regular)` Liquid Glass，macOS 13–15 回退为带 9-slice 圆角 `maskImage` 的 `NSVisualEffectView(.hudWindow/.popover)`，彻底消除黑色浮窗四个圆角外边缘的白色矩形残影；修复确认视图上下颠倒、缺失 SF Symbol（`xmark.rectangle.stack` → `rectangle.stack.badge.minus`）及深浅色实时切换时文字色彩未刷新的问题。
  - 新增零依赖离线拼音引擎 `QuickTools/QuickPinyin.swift`：支持全拼、简拼、混拼、英文词首字母、常见多音字词组修正（`重新`/`重启`、`调高`/`调低`、`音乐`、`银行`、`长度` 等）及 `ü`/`v` 双向容错（`lvyou`/`luyou`、`lvse`/`luse`），文件搜索关闭宽松模糊与无意义音节中部子串误命中。
  - 支持系统指令前几个字母提示：输入 `qu` / `qui` / `quit` 默认将「退出全部应用 (`quitall`)」排在首位，下方列出运行中应用；输入 `quit ` 或 `quit wx` 进入纯应用筛选（支持拼音）；`eject` / `ejectall` 保持一致规则；新增 `Tab` 一键补全及中文自然同义词（保留英文关键词自定义改名语义）。
  - 文件搜索默认范围迁移为整个用户目录 `~`（自动跳过 `~/Library`、隐藏项、符号链接、`.app` 及 `node_modules`/`DerivedData`/`Pods`/`Carthage`/`__pycache__`；显式添加 `~/Library` 子目录仍可索引），索引升级为 `files-v2.sqlite`（含 `name`/`pinyin`/`initials`/`mtime` 三列 FTS5 trigram 索引），`QuickFolderWatcher` 按相对路径过滤噪声事件；设置页补充「恢复用户目录」按钮。
  - 扩充文件类型词（`视频`/`音频`/`文档`/`表格`/`演示`/`keynote`/`压缩`/`代码`/`markdown`），空文件查询 `\` 按修改时间倒序展示最近文件，普通模式未命中应用/指令/项目时自动回退文件索引；增加不保存文件搜索历史的轻度本机频次/最近使用权重（`quickTools.frecency.v1`）。
  - 同步更新 `docs/designs/002-quick-tools.md` 并补充拼音、多音字、`quit → quitall`、目录跳过/监听过滤、四角透明像素及深浅双色截图测试。
- 汇总并入工作区自 `0.2.70` 以来的全部重构、图标规则收口、配色与排版精修、导航快捷键、能效优化及后台服务检测修复（详见下方 `0.2.71`–`0.2.77` 记录）。

## [0.2.77](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.77) - 2026-12-28

- **侧栏与子标签顶栏微调**：
  - 加宽侧栏（`186 pt → 194 pt`）并为「通用设置」固定水平尺寸与收紧版本号宽度，修复 `通用...` 截断。
  - 在多子标签分组顶栏统一隐藏单页副标题，消除切换子标签时标签栏的垂直跳动。

## [0.2.76](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.76) - 2026-12-28

- **全页布局、交互与文案打磨**：
  - 「应用卸载」修复双栏在默认宽度下被 `ViewThatFits` 垂直折叠的问题，改用 `GeometryReader` 等高双栏（≥620 pt 并排），补齐离页 `cancelScan()` 与 5 分钟扫描缓存，精简搜索占位符。
  - 「快捷键查询」补齐「查询冲突」标签并统一按钮样式；「菜单栏」将悬浮开关收口为右对齐 `SettingsRow`；「PDF 处理」将模式切换移入英雄区底栏，精简「开始压缩」按钮及重复 DPI 标签与多余措辞；「图片翻译」确立主 CTA 按钮；「剪贴板」分隔开关与操作按钮；「键位直达」缩短卡片标题并适配长名称缩放；「显示器」隐藏页脚原始 `VID/PID` 至悬浮提示；「键盘管理」去除来源文本中的原始 `0x` 十六进制与 `sender 0`；「电源与休眠」统一暖色视觉并去除原始 `(0)`/`(1)`。
  - 「截图」在快捷键冲突提示旁新增「改用空闲键」一键探测并绑定空闲预设组合键（`CarbonSlot.inspect`）。
  - 工作台新增 `⌘0`（工作台）、`⌘1`–`⌘7`（七大分组）、`⌘,`（通用设置）与 `⌥⌘←`/`⌥⌘→`（切换子标签）导航快捷键；侧栏分组新增 `5 pt` 实时运行状态圆点；顶栏开关补齐「已启用 / 已停用」状态文字并去掉重复文案；已包含 `SettingsHero` 的页面隐藏重复副标题避免竖向裁切。
- **能效与内存回收优化**：
  - 「设备互联」将状态巡检定时器放宽至 4 s（`tolerance = 1.0`），BLE 近邻保活监听低电量模式并自动暂停持续扫描。
  - 「图片翻译」改为并行探测本机 loopback `/models` 端点（1.0 s 超时）并缓存最近可用地址。
  - 关窗释放工作台视图后，在后台 `utility` 队列异步执行 `malloc_zone_pressure_relief(nil, 0)` 回收空闲内存页。
- **代码一致性收口**：
  - 清理全部剩余 5 处 `.buttonStyle(.borderedProminent)` 以及 13+ 处裸 `.orange`/`.green`（统一使用 `WorkbenchColors` / `SettingsPalette` 语义色）。

## [0.2.75](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.75) - 2026-12-28

- **图标规则收口与品牌图标精致化**：
  - 移除「通用设置 → 菜单图标样式」卡片（`MenuIconSettingsView.swift`）与 Finder 设置页的单项/批量改图标控件及 `QuintBarMenuLabel` 分支。
  - 固定语义规则：仅 QuintBar 自身入口（Finder 合并根菜单「QuintBar」与工具栏图标）使用彩色品牌 Logo，其余全部菜单项统一使用各自业务语义的单色 SF Symbol（覆盖 `FinderSync`、`QuintBarMenuIcons`、`QuintBarMenuLabel`）。
  - 精修 `FinderCommand.semanticSymbol`（修正 `apple.terminal` 的 macOS 13 兼容问题并区分 `link`/`doc.on.clipboard`/`arrow.forward.folder`/`play.rectangle`/`doc.zipper`/`character.cursor.ibeam`/`terminal.fill`），并将侧栏「效率启动」改为 `magnifyingglass.circle`；Finder 设置页统一改用 `SettingsCard` 与静态语义图标徽标。
  - 精修 `renderBrandLogo`（`FinderMenuIcons` 与 `AppKitCompatibility`）及 `Brand.swift` 菜单栏模板比例：对称开口 Q 环、洁净间隙、单线裁切边框及 `@1x`/`@2x`/`@3x` Retina 位图。
  - 同步更新 `Finder/Tests/Menu/main.swift` 契约测试与 `VersionUpdatePanel.swift` 更新记录。

## [0.2.73](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.73) - 2026-12-28

- **内容页视觉与可读性全面精修**：
  - 修复暗色模式下全局 `.tint` 使用暗褐红 `rgb(0.56, 0.25, 0.16)` 导致次级按钮、链接与图标按钮低对比度发暗的根因：拆分 `accent`（高可读亮桃橙 `#FFB88A` / 深陶土 `#A3381C`）、`primaryFill`/`primaryInk`（主按钮显式深墨配亮桃 / 白字配深陶土）与 `attention`（高对比亮琥珀 `#FACC70` / 暖褐 `#99570A`），并统一替换全局裸 `.orange`/`.green` 与 `.borderedProminent` 按钮。
  - 彻底重做 `SettingsHero`（左识别区 + 右操作区单行均衡排布，窄屏自动折行）与 `SymbolTile`（柔和微透底色 + 细描边，去除刺眼渐变方块与投影及图标/按钮撞色）。
  - 修复「截图」页「暂存架」单独占行留白问题，移入英雄区右侧并列；统一 `ShortcutRecorder` 固定宽度与右沿垂直对齐（`重试`/`清除` 移至左侧）。
  - 为禁用态主按钮改为中性微透底色与清晰灰字；为 `WorkbenchPillButton` 增加 `fixedSize` 并精简「图片压缩」质量行文案，消除 `精简...` 截断与残留 `ImageIO` 术语。

## [0.2.71](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.71) - 2026-12-28

- **精简与文档对齐**：
  - 移除无引用的早期 Logo 探索稿 `Design/LogoOptions/`（8.23 MB）、已完成的 `docs/plan/` 与 `docs/advices/` 过程文件、历史风扇实测快照 `Fans/Tests/evidence/` 与闲置脚本 `Scripts/idle-sample.c`。
  - 修复 `App/Tests/OnlineUpdate/run.sh` 缺失 `docs/acceptance/` 的断裂断言，对齐 `Scripts/Release/distribution.json` 最低系统版本为 `13.0`，在 `.github/workflows/ci.yml` 补充核心模块单元测试。
  - 更新 `docs/ARCHITECTURE.md`、`docs/todo/README.md`、`README.md` 与 `docs/designs/SITEMAP.md`；将 `PermissionPanel` 迁出 `Core/DesignSystem/` 至 `App/Settings/PermissionPanel.swift`，删除冗余 `WorkbenchStyle.swift`，并将共享 `WorkbenchPillButton` 并入 `GlassAppearance.swift` 消除 6 处重复实现。
- **可靠性、新机安装与性能优化**：
  - 修复 `AppBackgroundServiceInspector.liveRunLaunchctl` 管道缓冲死锁（并发排空 stdout/stderr，避免输出超 64 KB 超时）。
  - 修复 `CrossScreenTransport` 监听器与发现服务的 fd 复用竞态，降低空闲 `poll` 唤醒频率，消除 `CrossScreenLinkController.statusTick` 重复探测系统与通用控制开关。
  - 优化 `WindowShakeMonitor`：普通内容区点击不再启动 50 Hz AX 轮询，仅标题栏按下或实际拖拽时启用，并降至 30 Hz 采样。
  - 修复 `ToolModel.ensureFinderExtensionSessionIfNeeded` 触发 `pluginkit -e ignore` 后未清除工具栏一次性注册标记导致按钮消失的问题；为 `resetPermissions` 的 `tccutil` 调用补充 5 秒超时保护；补充 `menuIconObserver` 释放与 `NSLocalNetworkUsageDescription`。
  - 改善全新 Mac 安装与更新体验：`build-config.sh` 缺失 SDK 时明确提示 `xcode-select --install` 并修正 shim 路径；`SourceUpdate.swift` 先行检测命令行工具避免触发系统 Python shim 弹窗；`source_update.py` 扩展工具链 PATH、透传签名初始化错误并修复进度匹配；`install.sh` 补齐不可写目录与缺工具提示。
- **GUI 与文案重构**：
  - 侧栏从平铺 23 项收敛为 9 个清晰入口（配合页面顶部紧凑子标签栏），在 `808×568` 最小窗口高度下无需滚动即可完整展示，且保留全部既有路由与快捷键。
  - 修复 `QuickToolsWindow` 强锁浅色外观与深紫配色，改为跟随系统浅/深色主题与统一陶橙强调色、16 pt 圆角。
  - 重整 `VersionUpdatePanel` 发布记录（补齐至 `0.2.71`、修复倒序与重复项）。
  - 精简各功能页冗余与防御式/底层术语表达，为 `AppUninstaller`、`ImageTools`、`PDFTools` 双栏工作区补充 `ViewThatFits` 窄窗自适应。

## [0.2.70](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.70) - 2026-12-28

- 强化「文件与设备 → 应用卸载」（`AppUninstaller`）后台服务残留检测与卸载前自动停用保护：
  - 新增 `AppBackgroundServiceInspector`：扫描目标应用内嵌的 `SMAppService` `Contents/Library/LaunchAgents` / `LaunchDaemons` / `SystemExtensions`、外部 `~/Library/LaunchAgents` 及 `/Library/Launch*` 关联 plist，并结合 BSD 全进程表（`proc_listallpids` / `proc_pidpath`）与 `launchctl list` 反查无界面后台进程（补齐 `NSWorkspace.runningApplications` 的后台守护进程盲区），同时将 `~/Library/LaunchAgents` 纳入安全白名单关联数据检索（保持默认不勾选）。
  - 卸载前自动防弹窗保护：在将 `.app` 移入废纸篓前，自动对匹配到的用户态 `SMAppService` / `launchd` 服务执行 `launchctl disable` + `launchctl bootout` 并温和退出用户态无界面后台进程（带 label 字符白名单防注入校验，且支持打断 `KeepAlive` 拉起循环），杜绝应用删除后后台残留服务反复触发系统 `CoreServicesUIAgent`「找不到该文件。」模态弹窗。
  - 系统级服务透明指引（零静默提权）：对检测到需管理员权限的 root `LaunchDaemon` 与 `DriverKit` / `SystemExtension`，在应用详情页、卸载确认弹窗与卸载后顶部提示条中醒目展示，提供一键复制精确 `sudo launchctl disable/bootout` 清理命令与直达「系统设置 → 通用 → 登录项与扩展」入口。

## [0.2.69](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.69) - 2026-12-27

- 原位融合升级「窗口与桌面 → 显示器」（`R09 屏幕助手`，零重复侧栏页面、零新增常驻状态栏图标）：
  - 多显示器硬件指纹记忆：按 `Vendor + Product + Serial` 独立记忆每台显示器的亮度与暖色设置，热插拔或切换主副屏后自动归位；100% 兼容保留 `MSI MD342CQP` `2580×1080` 2× HiDPI 系统覆盖安装/备份/还原能力。
  - 三层异步调光与系统夜览：内建屏/苹果屏走 `DisplayServices` 原生硬件背光；外接屏由独立后台 `DisplayDDCActor` 异步探测 `IOAVService` DDC/CI VCP `0x10`（最新值合并节流保障 VESA 55ms 间距、绝不阻塞主线程），不可达时诚实标注并降级为带 `≥ 0.22` 防黑屏下限的 `CGDisplayTransfer` 软件调暗（升级回硬件背光或退出时自动还原 ColorSync）；联动 `CoreBrightness` 系统夜览（带 `NSGetSizeAndAlignment` 运行时结构体边界校验）及单屏独立低蓝光暖色滑杆。
  - 全显示器 HiDPI/1× 分辨率与刷新率安全切换：试用期采用 `.forAppOnly` 会话级提交并内置 15 秒超时自动回滚（支持连续未确认切换锚定原始安全模式、确认后固化 `.permanently`，同时接入自动更新空闲守卫）。
  - 状态栏快捷控制：既有状态栏展开面板内嵌紧凑亮度滑杆与夜览开关（`DisplayMenuBarQuickStrip`），状态栏右键菜单与全局快捷键/手势同步支持「当前屏幕亮度 +/-」与「切换夜晚护眼」。
- 新增「输入 → 键位直达」（`R04`）：
  - 59 键物理 ANSI 键帽可视化映射（按硬件虚拟 `keyCode` 建模防中英文输入法漂移，含 `F`/`J` 盲打定位凸起），支持绑定本机应用（`bundleID + fallbackPath` 稳定标识与卸载缺失修复提示）及 15 项 QuintBar 高频内置动作。
  - 双模触发：模式一通过全局热键弹出 `888×452` 居中物理键帽浮窗，单键即刻启动且不向后台窗口泄漏字符、长按不重复触发；模式二可选开启修饰键（默认 `⌃⌥`）免弹窗后台直达，采用独立 Carbon `'KYLN'` 差分槽位管理，在安全输入与快捷键录制期间自动静默并支持录制转发与跨模块双向冲突自检。

## [0.2.68](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.68) - 2026-12-27

- 补齐截图工作流与全预览界面的【翻译】直达入口：
  - 截图下方菜单：选区截图底部悬浮工具栏新增「翻译」按钮（支持 `⌘T` 快捷键一键送入图片翻译悬浮对照窗且不重复弹出右下角结果卡），截图结果悬浮卡底部栏、滚动长截图面板与截图背景美化面板同步新增「翻译」按钮。
  - 预览右键菜单：选区截图编辑预览、右下角截图结果卡与缩略图、钉图悬浮窗、长截图拼接预览、屏幕 OCR 截图预览、快捷工具（`⇧⌘K`）空格 `QLPreviewView` 快速预览、暂存架图片条目、剪贴板历史列表及右侧大图预览（支持 `⌘T`）与图片处理对比舞台右键均补齐「翻译图片…」选项。

## [0.2.67](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.67) - 2026-12-27

- 新增「文件与设备 → PDF 处理」（`R08`）：纯本机离线动态三档 `QuartzFilter` 分页流式压缩（高清 `220 DPI` / 均衡 `144 DPI` / 极限 `96 DPI`）与原生页面工坊（多文件带章节目录合并、按页码表达式拆分提取、单页 90° 旋转/剔除、高清 PNG/JPEG 导图）：
  - 前置 `CGPDFDocument` 预检识别 `/Sig` 数字签名、`/AcroForm` 交互表单与密码加密锁（签名文档需显式确认副本签章失效后方可执行，加密文档压缩/拆分后默认自动继承原打开密码保护）；
  - 压缩后自动递归克隆回填 `PDFOutline` 多级目录书签与可点击超链接，正确保持 `/Rotate 90/270` 横版页面尺寸，支持无文字扫描件可选嵌入离线 Vision OCR 文本层，并提供单页光学分屏拉帘清晰度对比预览，全部通过 `O_CREAT | O_EXCL` 输出独立无冲突副本。
- 新增「捕获与识别 → 图片翻译」（`R05`）：纯本机优先的多入口图片 OCR 语义段落聚类、离线翻译与原位版面回填引擎：
  - 基于 Vision 33 语种自动识别与几何邻近行段落聚类（自动消除跨行连字符断句并隔离双栏/纯数字噪声）；
  - 默认严格离线双通道路由：优先调用系统离线 `Translation.framework`（macOS 26+ 无头 `TranslationSession` / macOS 15 桥接）与本机回环 `oMLX`（`127.0.0.1:8000` 全图段落上下文翻译，含 `URLSession` 重定向越界拦截防泄漏门禁），可选开启自定义 OpenAI 兼容端点（API Key 存本机 `0700`/`0600` `AES-GCM` 文件，且仅发送纯文本段落 JSON）；
  - 双模态外环中位色擦除与复杂纹理毛玻璃底托结合 `CoreText` 二分字号自适应回填，支持工作台与 `864×536` 毛玻璃悬浮对照窗分屏拉帘扫视、双语段落实时校对重绘、`O_CREAT | O_EXCL` 另存副本，以及 Finder 右键、快捷工具（`⇧⌘K` 空格预览内按 `⌘T` 直达）、全局热键/手势框选与剪贴板历史浮窗四入口联动。

## [0.2.63](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.63) - 2026-12-27

- 新增中性暗色/亮色自适应毛玻璃次级按钮样式（`WorkbenchNeutralButtonStyle`），消除深色模式下次级按钮受外层 `.tint` 或 `.labelColor` 影响产生的高亮纯白/橙色干扰，使每页主操作焦点更纯粹；同步锁定胶囊单行排版、去除像素尺寸千分位逗号并补齐应用详情头部完整日期展示。

## [0.2.61](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.61) - 2026-12-27

- 升级剪贴板历史、图片处理与应用卸载三项新模块的原生视觉与交互体验，全面对齐 QuintBar 曜石黑与暖赤陶（`WorkbenchColors` / `WorkbenchBackdrop` / `.workbenchGlassButton`）设计体系：
  - 剪贴板历史：`792×504` 毛玻璃悬浮面板支持分类计数胶囊、`⌘1`…`⌘9` 键帽一键直达、行内图片圆角缩略图与键帽图例底栏；设置页整合可视化容量预算条与带真实应用图标的隐私忽略芯片网格。
  - 图片处理：新增交互式分屏拉帘原图/输出画质对比舞台（支持自由拖拽分割线与输出/原图切换）、队列异步缓存缩略图，以及格式/质量预设/最长边胶囊操控台。
  - 应用卸载：重构为一屏完整可见的等高主从双栏布局（默认 `1048×710` 窗口下无需外层滚动即可直达底部废纸篓操作栏），新增应用磁盘占用相对比例条、关联目录分类图标与「本体 + 已选关联数据」空间构成条。

## [0.2.60](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.60) - 2026-12-27

- 修复真机 GUI 端到端测试发现的 4 项交互细节：应用卸载页输入关键词筛选或切换保护开关后自动将右侧详情同步至当前可见首项（防止误操作已隐藏的旧选中项）并优化长应用名排版；剪贴板历史浮窗每次呼出默认聚焦最新首条记录，并在搜索框中文拼音输入法候选词未上屏（`hasMarkedText`）时礼让回车与方向键。

## [0.2.59](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.59) - 2026-12-27

- 新增「输入 → 剪贴板历史」（`R03`）：默认关闭；开启后以本机 `0700`/`0600` `AES-GCM` 加密保存最近复制的文本、图片与文件引用（默认 100 条 / 128 MiB，零钥匙串弹窗、不进入可携带配置导出）；主线程防撕裂采样并跳过密码管理器、保密/临时剪贴板项与安全输入态，支持全局悬浮检索、固定条目、退出自动清空与可选自动粘贴。
- 新增「捕获与识别 → 图片处理」（`R07`）：纯离线 `ImageIO` 批量图片压缩与动态格式转换，支持工作台拖拽对比预览（200ms 防抖体积预估）、Finder 右键「压缩与转换图片…」与快捷工具（`⇧⌘K`）三入口联动；默认剥离 `{GPS}` 与 IPTC 地理位置标签，通过 `O_CREAT | O_EXCL` 输出无冲突副本且绝不修改原图。
- 新增「文件与设备 → 应用卸载」（`R06`）：扫描本机应用磁盘分配大小与 Spotlight 最近使用时间，自动保护系统/SIP 应用与 QuintBar 自身；支持在 `~/Library` 9 类白名单子目录核对精确 `CFBundleIdentifier` 关联残留（排除同前缀已安装兄弟应用、默认全部不勾选），经运行态检测与 TOCTOU 二次复核后统一移入系统废纸篓（支持 Finder「放回原处」恢复）。

## [0.2.58](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.58) - 2026-12-25

- 新增并重构「文件与设备 → 设备互联」与菜单栏「设备互联」入口（系统「通用控制」有线增强伴侣）：不再自研捕获或注入键鼠事件，将指针、原生多指触控板手势及 2~3 块屏幕排列（含外接屏与笔记本内屏）完全交给 macOS 原生「通用控制」，消除双光标移动与边缘卡顿。
- 双通道防断联与免配对亮屏联动：启用后双端运行 BLE 脉冲广播与持续扫描保活；同时在雷雳网桥（`bridge0`）上通过链路本地 UDP 自动发现对端、建立轻量 X25519/ChaCha20-Poly1305 控制通道（仅交换心跳、屏幕状态与唤醒信号），主控端亮屏解锁后自动唤醒被控端显示器（Studio Display 实测约 0.30 秒点亮）。
- 主控端专属「一键断开（带走设备前）」↔「恢复连接」：通过 `ByHost/com.apple.universalcontrol` 与系统 `com.apple.universalcontrol.notifications.displays-preferences` Darwin 通知实时挂起/恢复本机通用控制并暂停保活（不改动系统蓝牙，不影响无线键鼠或耳机），恢复时自动发唤醒脉冲点亮对端屏幕。
- 彻底移除跨屏模块的 Keychain 调用：本机设备标识改用 `~/Library/Application Support/QuintBar/CrossScreen`（`0700`/`0600`）本地文件存储，重装或升级 QuintBar 不再弹出钥匙串密码框。

## [0.2.37](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.37) - 2026-12-22

- 主程序通过 Launch Services 启用节省内存的分配选项，减少关窗后保留的空闲内存。启动时从进程环境移除该选项，避免传给其他程序。
- 上次截图复用已生成的 PNG。大幅标注截图交付后，在后台尝试无损压缩已脱敏的底图，保留可编辑标注和阴影。清除或替换截图会取消旧任务。
- 鼠标和窗口沿一个方向移动时，跳过不可能构成往返晃动的重复计算。手势触发次数和移动距离保持不变。

## [0.2.35](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.35) - 2026-12-22

- 键盘文字改用本机加密文件，按键、预览、保存和删除都无需访问钥匙串。旧规则保留触发键、步骤和生效应用，原文字在「键盘管理」中重新录入一次。旧钥匙串条目不会被读取或删除。
- 「权限与签名」继续显示当前副本的签名信息，移除向登录钥匙串导入开发证书的入口。源码构建所需的代码签名由独立构建工具处理。

## [0.2.34](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.34) - 2026-12-22

- 监控面板和系统监控页可见时每 3 秒更新。收起后只每 30 秒采集顶部已选的指标，保留普通图标时暂停采样。趋势图按真实采样时间显示。
- 修复风扇监控长期运行时临时读缓冲区持续累积的问题。收起下拉面板后释放图标与渲染资源，保留短时间内快速重开的能力。
- 关闭工作台时解除视图引用，滚动和拖动时减少对窗口位置的重复查询。手动原地升级前若应用只在菜单栏运行，升级后维持相同状态。

## [0.2.31](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.31) - 2026-12-22

- 修复使用 macOS 15.5 SDK 构建系统监控时，趋势图坐标计算触发的 Swift 类型推断错误。为单点、空数据、越界值和全零趋势补充回归检查。
- 移除 OCR 文本行对 `CGRect` 可哈希性的依赖，兼容未提供该能力的旧 SDK。
- Finder 扩展沿用主程序的 SDK 能力开关，避免用较新的 Swift 编译器构建旧 SDK 时误用新版菜单接口。

## [0.2.30](https://github.com/fengyueyugu/quintbar/releases/tag/v0.2.30) - 2026-12-22

[对比 GitHub 上一次源码发布 v0.2.11](https://github.com/fengyueyugu/quintbar/compare/v0.2.11...v0.2.30) · [功能图解与安装说明](README.md)

### 新增

- [快捷工具](docs/designs/002-quick-tools.md)支持在工作台按 ⇧⌘K 搜索应用、文件、项目和 18 条系统指令。支持多关键词与文件类型过滤、Quick Look 预览、Finder 定位、iTerm 打开项目和高影响操作确认。
- [键盘管理](docs/designs/001-keyboard-management.md)自动识别设备。可一键互换左右 Option 与 Command，按应用编排组合键、等待与文字。文字在本机钥匙串保管，界面仅显示脱敏预览，提供固定样本试按。
- 系统监控可在菜单栏组合实时指标，展开查看 CPU、网络、内存、磁盘、温度与转速。点按卡片查看趋势、进程排行和可用的磁盘健康信息。支持自定义五个应用与文件夹入口和六项系统操作。

### 改进

- 状态栏按显示器过滤用户应用，补齐被挤出屏幕的图标，空清单自动收起。监控与应用区支持切换顺序、折叠和记忆状态。
- 选区截图支持菜单、子菜单、弹窗、窗口和桌面。抓取菜单展开时的画面，默认保留 QuintBar 工作台和设置窗口，可在截取方式中切换。
- 屏幕划词扩展为七项操作，支持按应用暂停或按住 ⌥ 触发。快捷键查询先展示本机 QuintBar 绑定，录入后按需查询外部占用。快捷键录入适配已生效的改键，手势可呼出快捷工具。
- 监控和风扇页共用温度与转速采样，改进传感器读数缺失时的显示。临时保持亮屏与合盖不眠沿用电源保护设置。
- 更新自动化权限说明、本机签名与覆盖安装检查。正式源码包和更新器统一按 0.2.0 及以上版本校验，保留旧 Git 历史的本地构建能力。

---

以下为早期开发记录，保留原版本编号。实际公开版本及其顺序以 [GitHub Releases](https://github.com/fengyueyugu/quintbar/releases) 为准。[查阅此前的完整发布说明](https://github.com/fengyueyugu/quintbar/blob/21d4a4a4b1a5c195c42cba43cff69ac6d93e7da3/docs/release/source-release-notes.md)

## [0.4.1] - 2026-12-16

### Added
- **Multi-version macOS & SDK Compatibility (macOS 13.0 – macOS 27)**:
  - Lowered minimum deployment target from macOS 14.0 to **macOS 13.0 (Ventura)** across the main app, Finder extension, and native helpers.
  - Added unified build/environment detector (`Scripts/build-config.sh`) and centralized Swift source manifest (`Scripts/sources.sh`) supporting **macOS 13 / 14 / 15 / 26 / 27 SDKs** via explicit compile-time capability flags (`QUINTBAR_SDK_MACOS_*`).
  - Added build-time optional module pruning & automatic graceful degradation (`--min-macos`, `--without-gestures`, `--without-fans`, `--without-finder`, `--strict`). Machines without Rust 1.85+ automatically build QuintBar with Trackpad Gestures cleanly disabled instead of failing compilation.
  - Added `Core/Compatibility/` (`QuintBarCapabilities`, `QuintBarAppKitCompat`, `SwiftUICompatibility`, `QuintBarScreenCaptureCompat`), including a ScreenCaptureKit `SCStream` single-frame screenshot fallback for macOS 13 and native fallbacks for Liquid Glass (`NSVisualEffectView` / `.regularMaterial`), `ContentUnavailableView`, `.onChange`, `.onKeyPress`, `NSCursor.FrameResizePosition`, and `NSMenuItem.sectionHeader`.
  - Added a **系统兼容与构建能力** diagnostic card in Settings showing runtime macOS version, build SDK, deployment target, and active/degraded modules.
- **Open-Source Community Infrastructure**:
  - Added MIT `LICENSE`, `CONTRIBUTING.md`, `SECURITY.md`, `CHANGELOG.md`, `docs/ARCHITECTURE.md`, `.editorconfig`, GitHub Issue/PR templates, and `.github/workflows/ci.yml`.
  - Added automated 5-tier simulated SDK (13/14/15/26/27) + feature-pruning compile matrix checks into `./test.sh`.

### Changed
- **Layered Architecture & Code Organization**:
  - Introduced `Core/Compatibility/` and `Core/DesignSystem/` for cross-module infrastructure and design tokens.
  - Reorganized 45 flat files under `App/` into domain packages: `App/Shell/`, `App/MenuBar/`, `App/Shelf/`, `App/Plugins/`, `App/Updates/`, `App/Configuration/`, and `App/Settings/`.
  - Decomposed the largest multi-responsibility files (`App/Shell/main.swift`, `WindowGather/WindowGatherController.swift`, `Screenshots/AreaCaptureEditor.swift`, `Selection/SelectionCopyController.swift`, `Screenshots/ScreenshotTool.swift`) into focused, maintainable extensions and view files.
  - Updated `Scripts/install.sh`, `Scripts/SourceUpdate/package.py`, and `Scripts/SourceUpdate/QuintBar-Upgrade.command` to support macOS 13+ and optional Finder extension builds.

## [0.3.3] - 2026-12-15
- Added custom local audio ringtones (MP3/M4A/WAV/AIFF/CAF) with native background playback for user reminder plugins.

## [0.3.2] - 2026-12-15
- Fixed online updater version parsing to support cross-major upgrades and `.0` patch releases (e.g., `0.4.0`, `1.0.0`).

## [0.3.1] - 2026-12-15
- Added local user web plugins (AI prompt generator, hot installation, management UI) and empty-hand pointer shake quick menu.

## [0.2.28] - 2026-12-14
- Fixed titlebar glass continuity in gesture test and Finder transfer result windows (PR #1).
