# QuintBar Architecture

QuintBar 是一套本地优先的原生 macOS 效率工具箱（Swift + AppKit + SwiftUI + Rust + C/Objective-C），围绕**低依赖、原生性能、跨版本兼容与最小权限隔离**设计。

## 1. 分层目录总览

```text
quintbar/
├── Core/                         # 跨模块基础层（零业务依赖）
│   ├── Compatibility/            # macOS 13–27 SDK/OS 垫片与编译期能力注册表
│   │   ├── QuintBarCapabilities.swift
│   │   ├── AppKitCompatibility.swift
│   │   ├── SwiftUICompatibility.swift
│   │   └── ScreenCaptureCompatibility.swift
│   └── DesignSystem/             # 色彩、玻璃/毛玻璃降级材质、工作台组件与品牌图标
│       ├── AppearancePreference.swift
│       ├── Brand.swift
│       ├── GlassAppearance.swift
│       └── WorkbenchStyle.swift
├── App/                          # 宿主应用层（按领域分包）
│   ├── Shell/                    # 入口、AppDelegate、工作台主壳、全局快捷命令与鼠标晃动菜单
│   ├── MenuBar/                  # 状态栏图标、刘海区溢出检测与 macOS 27 系统双箭头接管
│   ├── Monitor/                  # CPU、内存、网络、启动盘及风扇采样，点击详情、按需进程 I/O 排行与快捷控制
│   ├── Shelf/                    # 持久化暂存架与原生 AppKit 多文件拖拽
│   ├── Plugins/                  # 本地网页插件运行时（WKWebView 沙箱、存储、提醒与音频）
│   ├── Updates/                  # 在线源码更新控制器、Sigstore 验签桥接与空闲更新守卫
│   ├── Configuration/            # 可携带配置导出、差异预览与可回滚事务化导入
│   ├── Settings/                 # 权限身份校验、OCR 设置与手势绑定视图
│   └── Tests/                    # 宿主与集成测试套件
├── Screenshots/                  # 区域/窗口/滚动截图、标注编辑器、短录屏与离线 Vision OCR
├── WindowGather/                 # 多显示器窗口汇聚、工作区模板、恢复撤销与重开自动归组
├── Gestures/                     # 触控板多指手势（Rust 识别核心 + C MultitouchSupport 采集进程）
├── Selection/                    # 屏幕划词（AX 文本提取 + 兼容策略 + 悬浮动作条）
├── Keyboard/                     # 键盘发现、按设备改键、可视化多步操作与本机加密文件
├── KeyLauncher/                  # 键位直达：59 键物理 ANSI 键帽映射、浮窗单键启动与修饰键免弹窗直达（应用 + 内置动作）
├── Clipboard/                    # 剪贴板历史（0700/0600 AES-GCM 本机加密存储、保密项过滤、悬浮面板与可选自动粘贴）
├── ImageTranslation/             # 多入口图片翻译（Vision 33 语种段落聚类、Apple Translation / 本机 oMLX 路由与原位版面回填）
├── ImageTools/                   # 本地图片批量压缩与动态格式转换（ImageIO 离线编解码、默认剥离 GPS、O_EXCL 副本输出）
├── PDFTools/                     # 本地 PDF 处理（CGPDF 签名/加密预检、动态 QuartzFilter 分页流式压缩、书签回填与页面工坊）
├── AppUninstaller/               # 应用体积/最近使用扫描、9 类 ~/Library 精确 Bundle ID 残留核对与废纸篓可恢复卸载
├── CrossScreen/                  # 双机跨屏：雷雳网桥加密会话、配对、输入转发、BLE 保活与按需远端画面
├── QuickTools/                   # 应用与项目启动器、文件名索引、Quick Look 和系统指令
├── Shortcuts/                    # 全局/应用快捷键索引、Electron 菜单扫描与前台应用速查
├── Finder/                       # FinderSync 右键扩展（QuintBarFinder.appex）与文件传输宿主
├── Fans/                         # AppleSMC 温度/转速遥测与签名隔离的限时散热助手/服务
├── Power/                        # 出行休眠体检、阻止休眠扫描、服务器常驻与内建屏防偷窥黑屏
├── Display/                      # 多显示器屏幕助手：硬件指纹记忆、三层亮度/夜览调光、15 秒回滚分辨率/刷新率与已验证机型 HiDPI 覆盖
└── Scripts/                      # 统一构建配置、源码清单、安装器、签名连续性与验收脚本
```

## 2. 多版本 macOS / SDK 兼容架构

QuintBar 的最低部署目标为 **macOS 13.0 (Ventura)**。测试脚本使用当前工具链模拟 **13 / 14 / 15 / 26 / 27** 五组 SDK 能力开关，检查各分支能否无警告编译。实际构建请使用与编译器匹配的 SDK，详见[安装与更新](../README.md#安装与更新)。

```mermaid
flowchart LR
    A["Scripts/build-config.sh"] -->|"探测 SDK / 部署目标 / Rust"| B["编译期宏 (-D QUINTBAR_SDK_MACOS_*)"]
    A -->|"探测或参数裁剪"| C["模块开关 (-D QUINTBAR_DISABLE_*)"]
    B --> D["Core/Compatibility/*"]
    C --> D
    D --> E["App + 各功能模块"]
    E -->|"运行时 #available + 能力查询"| F["原生新特性 / 平滑降级回退"]
```

### 兼容分层原则

1. **构建期探测（`Scripts/build-config.sh`）**：
   - 自动读取 `xcrun --show-sdk-version --sdk macosx`，生成 `QUINTBAR_SDK_EXPLICIT` 与 `QUINTBAR_SDK_MACOS_{14,15,26,27}` 编译宏。
   - 自动检测部署目标（默认 `13.0`），确保不超过当前安装 SDK 版本。
   - 自动探测 Rust 1.85+ 工具链：未安装时默认自动降级禁用 `Gestures`（不阻断构建），也可通过 `--without-gestures` / `--without-fans` / `--without-finder` 显式裁剪或通过 `--strict` 强制检查。
2. **统一垫片层（`Core/Compatibility/`）**：
   - **视觉与 AppKit（`AppKitCompatibility.swift`、`GlassAppearance.swift`）**：macOS 26+ 使用原生 Liquid Glass（`.glassEffect`、`NSGlassEffectView`、`.glass` 按钮），旧系统或低版本 SDK 自动回退为 `NSVisualEffectView(.popover)` / `.regularMaterial` / `.bordered`。
   - **菜单栏与 WebKit（`AppKitCompatibility.swift`、`UserPluginWeb.swift`）**：macOS 27 专属 API（`preferredImageVisibility`、地理定位权限拒绝代理、系统双箭头接管）在旧 SDK 下条件屏蔽，低版本使用独立顶部备用入口。
   - **截屏与视频导出（`ScreenCaptureCompatibility.swift`、`ShortRecordingOutput.swift`）**：macOS 14+ 使用 `SCScreenshotManager.captureImage`，macOS 13 回退至 `SCStream` 单帧抓取；macOS 15+ 使用新异步 `AVAssetExportSession.export(to:as:)`，旧系统回退至 legacy export。
   - **SwiftUI 兼容（`SwiftUICompatibility.swift`）**：封装 `quintbarOnChange`、`QuintBarEmptyStateView`、`quintbarFocusEffectDisabled`、`quintbarOnVerticalArrows` / `quintbarOnSpaceKey`，让 macOS 13 与 14+ 保持一致交互。
3. **运行时可观测性（`QuintBarCapabilities`）**：
   - 在「通用设置 → 系统兼容与构建能力」面板实时呈现当前 macOS 版本、编译 SDK、最低部署目标与各模块启用/降级状态。
   - 被构建期禁用的模块在对应页面展示清晰说明与重编译启用提示，避免空壳按钮或运行时崩溃。

## 3. 进程边界与安全模型

| 组件 | 产物路径 | 语言/运行时 | 权限与隔离方式 |
| --- | --- | --- | --- |
| 主应用 | `QuintBar.app/Contents/MacOS/QuintBar` | Swift / AppKit / SwiftUI | 常规用户权限；按需申请辅助功能与屏幕录制 |
| 跨屏会话 | 主应用内 `CrossScreen/` | Swift / CryptoKit / POSIX Socket / CGEvent / CoreBluetooth | 默认关闭；仅在用户启用后运行，模式 A/B 互斥。设备密钥与配对记录保存在 Keychain；网络只绑定雷雳网桥链路本地地址；屏幕仅在主机请求且被控端授权时按需采集 |
| 触控板采集助手 | `Contents/Helpers/QuintBarTouch` | Rust (`staticlib`) + C | 独立子进程，通过原子管道向主进程上报手势事件 |
| Finder 扩展 | `Contents/PlugIns/QuintBarFinder.appex` | Swift (`FinderSync`) | 沙箱扩展进程，通过自定义 URL Scheme 与宿主协作 |
| 风扇控制助手/服务 | `Contents/Helpers/QuintBarFan{,Service}` | ObjC/C + Swift | 构建期将 SHA-256 封入 `Info.plist`，XPC 核对调用方 CDHash 与热安全上限 |
| 用户插件页面 | 运行时加载于 `WKWebView` | HTML/JS/CSS | 插件独立存储目录、显式能力声明、宿主托管提醒与音频播放 |
| 剪贴板历史 | 主应用内 `Clipboard/` | Swift / CryptoKit (`AES.GCM`) | 默认关闭；`0700`/`0600` 本地密文存储（零 Keychain 弹窗），强制跳过密码管理器与安全输入，绝不进入可携带配置导出 |
| 图片压缩与转换 | 主应用内 `ImageTools/` | Swift / ImageIO | 纯离线编解码，按系统实际支持格式动态暴露选项，默认移除 `{GPS}` 并通过 `O_EXCL` 输出独立副本，绝不覆写原图 |
| 图片翻译 | 主应用内 `ImageTranslation/` | Swift / Vision / Translation / CoreText | Vision 33 语种段落聚类，默认仅走 Apple 原生离线翻译与本机 `127.0.0.1` `oMLX` 回环端点（可选自定义密钥以 `0700`/`0600` AES-GCM 存放），外环色彩采样原位回填且不改原图 |
| PDF 处理 | 主应用内 `PDFTools/` | Swift / PDFKit / CoreGraphics / QuartzFilters | 前置检出 `/Sig` 数字签名与加密锁，动态 XML `.qfilter` 分页流式压缩并克隆回填目录书签，支持合并/提取/旋转并通过 `O_EXCL` 输出无冲突副本 |
| 应用卸载 | 主应用内 `AppUninstaller/` | Swift / Spotlight (`MDItem`) | 系统/SIP/自身受保护不可卸载；关联数据限定 `~/Library` 9 类白名单精确匹配且默认不勾选，经 TOCTOU 复核后仅移入废纸篓 |
| 显示器与屏幕助手 | 主应用内 `Display/` | Swift / CoreGraphics / DisplayServices / IOAVService / CoreBrightness | 内建屏走原生背光，外接屏由后台 `actor` 异步探测 DDC/CI 防止 I2C 超时卡死主线程，不可达时诚实降级为 ≥ 0.22 防黑屏 Gamma 软件调暗（退出自动恢复 ColorSync），分辨率切换内置 15 秒自动回滚 |
| 键位直达 | 主应用内 `KeyLauncher/` | Swift / AppKit / Carbon (`'KYLN'`) | 按物理虚拟 `keyCode` 建模防输入法漂移；浮窗单键消费不泄漏字符且防长按重放；免弹窗模式独立 Carbon 签名注册，在安全输入与热键录制时自动静默 |

[键盘管理](designs/001-keyboard-management.md)在主应用内使用 IOKit 发现设备。仅在用户启用、辅助功能已授权且有活动规则时安装 Quartz 事件回调。独立线程处理按键，文件读取、文字解密和操作执行在回调之外进行。每条规则有独立的本机密钥和密文文件，均限当前账户读取。快捷输入不访问钥匙串，偏好与配置导出不保存文字内容。

[快捷工具](designs/002-quick-tools.md)通过内置动作分发器接入菜单、全局快捷键和手势。应用发现复用 `AppShortcutScan` 的程序包清单。文件搜索只索引用户选择的目录，在后台生成 SQLite 快照，原子替换同范围索引。FSEvents 合并变更，搜索时刷新。系统指令使用固定操作，应用和卷在执行前再次校验身份。

[设备互联（通用控制增强）](designs/003-dual-mac-crossscreen.md)不拦截或注入键鼠事件，也不采集屏幕画面：指针、原生触控板多指手势与 2~3 块屏幕编排完全交给 macOS 原生「通用控制」。QuintBar 仅负责双端 BLE 脉冲广播/持续扫描保活、`bridge0` 雷雳链路本地 UDP 自动发现与 X25519/ChaCha20-Poly1305 轻量伴侣通道（交换心跳、屏幕状态与 `kIOPMUserActiveLocal` 临时亮屏请求），以及主控端基于 `ByHost/com.apple.universalcontrol` + Darwin 通知的一键断开/恢复；本机标识采用 `Application Support/QuintBar/CrossScreen` 下的 `0700`/`0600` 文件存储，避免本地自签升级触发钥匙串弹窗。

## 4. 构建、测试与发布流水线

- **统一源清单（`Scripts/sources.sh`）**：收敛 `Core/`、`App/` 及所有业务模块的 Swift 源发现逻辑，消除 `build.sh`、`test.sh` 与体验/回归脚本间的清单漂移。
- **确定性门禁（`./test.sh`）**：包含 Rust fmt/test/clippy、**5 档模拟 SDK（13/14/15/26/27）+ 全裁剪组合**的 `-warnings-as-errors` 类型检查以及全部模块单元测试。
- **源码发布（`.github/workflows/source-release.yml`）**：自动打包带 `SOURCE_VERSION` 的离线源码包与升级助手，通过 GitHub Sigstore Provenance 签名后发布。
