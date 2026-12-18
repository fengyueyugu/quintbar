<p align="center">
  <img src="docs/readme/app-icon.webp" alt="QuintBar 图标" width="92" height="92">
</p>

<h1 align="center">QuintBar</h1>

<p align="center">
  <strong>The vital 20% for macOS · 只留 macOS 最高频的 20%</strong><br>
  原生 Swift + Rust 打造的 macOS 效率工作台：在菜单栏里完成截图、录屏、离线 OCR、窗口汇聚、触控板手势与系统增强。
</p>

<p align="center">
  <a href="#核心能力">核心能力</a> ·
  <a href="#安装与更新">安装与更新</a> ·
  <a href="#系统兼容性">系统兼容性</a> ·
  <a href="docs/ARCHITECTURE.md">架构设计</a> ·
  <a href="CHANGELOG.md">更新日志</a> ·
  <a href="https://github.com/fengyueyugu/quintbar/releases">最新发布版</a>
</p>

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/readme/workbench-dark.webp">
  <img src="docs/readme/workbench-light.webp" alt="QuintBar 工作台：顶部快速发起截图、录屏和离线 OCR，下方一键恢复项目桌面与暂存架，侧栏涵盖全部效率工具">
</picture>

---

## 为什么是 QuintBar？

`Quint` 源自拉丁语「五分之一（20%）」。与其在 macOS 上同时维护 6～8 个常驻后台的独立小工具，QuintBar 将日常最高频的 **20% 核心桌面效率能力**收拢进一个原生、克制、离线优先的菜单栏工作台：

- **原生轻快**：AppKit / SwiftUI 原生界面 + Rust 状态机，适配 macOS Liquid Glass 与旧版毛玻璃材质。
- **离线隐私**：OCR 识别、配置存储、快捷键索引与本地插件全部在本机完成，无需账号、无云端上传。
- **即用即走**：关闭主窗口后自动收起 Dock 图标、静默驻留菜单栏，随时通过 **⌘K**、晃动鼠标或触控板手势呼出。

---

## 核心能力

### 1. 截图标注、问题复现录屏、离线 OCR 与暂存架

从工作台、快捷键或晃动鼠标快捷菜单发起捕获时，主窗口自动隐藏；选区工具栏支持 **Return** 复制、**⌘S** 保存、**⌘P** 钉图、**⌘J** 放入暂存架（钉图与入架不覆盖剪贴板）。

- **截图与标注**：支持框选、窗口与滚动长截图；内置箭头、矩形/圆/椭圆、文字、步骤序号与实心遮盖；结果卡可直接拖放至 Finder 或浏览器上传区，也可加背景或钉在桌面。
- **短录屏复现**：框选单屏区域录制最长 60 秒无声片段，拖动两端裁剪后保存或直接拖出 MP4，支持「稍后剪辑」暂留裁剪区间。
- **本机屏幕 OCR**：离线提取中英文文本，识别结果可直接编辑，按 **Return** 复制并返回原应用，或按 **⌘Return** 将截图与文本一并存入暂存架。
- **跨重启暂存架**：主动放入的截图、OCR 文本与 Finder 文件引用在重启后自动恢复（最多 20 项 / 128 MiB），关闭窗口后收起为屏幕右侧计数标签，空格快速预览、**⌘** 多选拖出。

<p align="center">
  <img src="docs/readme/ocr-result.webp" width="520" alt="屏幕 OCR 识别结果，中英文可直接编辑并一键复制"><br>
  <sub>离线中英文 OCR 识别与编辑校对</sub>
</p>

---

### 2. 窗口汇聚、可拖拽顶部切换条与工作区恢复

- **多布局平铺与最大化**：支持左右两等分、左右三等分、上下两等分、四等分及自定义汇聚区域；拖动分割线即可实时调整比例，自动避让程序坞与菜单栏。
- **可横向拖拽的顶部切换条**：每组窗口拥有独立悬浮切换条，支持通过左侧抓手**横向拖拽挪动位置**（避免遮挡标签页或关键信息）、**双击抓手一键居中**，并按显示器自动记忆位置。
- **项目工作区一键恢复**：将常用分组保存为「开发」「会议」等模板，恢复前直观预览目标屏、布局变化与待启动应用；恢复后 30 秒内支持「撤销移动」。
- **智能归组与晃动加组**：应用退出重开后自动回到原分组与分区；按住任意窗口标题栏在 2.6 秒内往返晃动 3 次，即可快捷加入已有分组；切换外接显示器时按显示器组合自动切换对应分组。

<p align="center">
  <img src="docs/readme/workspace-restore.webp" width="680" alt="QuintBar 工作区恢复预览，展示恢复前后三列布局对比、目标显示器与应用启动选项"><br>
  <sub>恢复工作区前预览目标显示器、布局变化与待启动应用</sub>
</p>

---

### 3. 触控板手势、快捷操作与输入增强

- **触控板手势（25 种手势）**：支持双指至五指轻点、双击、TipTap 与滑动；内置「测试手势」示范与三次跟练采用，可按全局或指定应用绑定 10 项内置动作与 35 种快捷键预设。
- **快捷操作（⌘K）与晃动鼠标菜单**：工作台内按 **⌘K**（或自设全局快捷键）模糊搜索并执行任意工具与用户插件；松开鼠标按键并在 4 秒内往返晃动 6 次，即可在指针旁呼出截图/录屏/OCR 快捷菜单。
- **快捷键查询与当前应用速查**：实时核对系统热键、AppKit 文本绑定、运行中应用菜单、Xcode / VS Code / Electron 扩展与 Carbon 独占占用，快速定位快捷键冲突。
- **划词复制**：拖选、双击或键盘选词后浮层一键复制；兼容微信、Safari、Chrome 等应用，自动跳过密码与受保护控件，支持为当前应用暂停 1 小时或改为仅按住 **⌥** 触发。

---

### 4. 状态栏、Finder、系统工具与 AI 用户插件

| 模块 | 核心能力 |
| --- | --- |
| **状态栏图标** | 一键展开被刘海挡住或挤出的菜单栏图标，支持按屏幕切换「隐藏 / 全部」及 macOS 27 原生双箭头接管。 |
| **Finder 扩展** | 右键菜单平铺新建文件模板（Word / Excel / PPT / Markdown / 代码等）、复制路径/URL、在终端/iTerm2/VS Code 打开选中项。 |
| **风扇控制** | 读取 CPU/GPU 测点温度与转速，支持限时增强散热与前后温差回执，按需授权、不保存系统密码（详见 [风扇授权说明](Fans/README.md#风扇授权)）。 |
| **电源与休眠** | 管理防休眠租约与合盖/黑屏策略，低电量自动安全回退。 |
| **显示器清晰放大** | 为已实测的 MSI MD342CQP 提供 2580×1080 @2× HiDPI（120 Hz）与原生 3440×1440 一键切换；保留原生输出，只放大界面。 |
| **配置迁移** | 将工作区、手势与常用设置导出为便携 JSON，支持导入前预览与失败回滚。 |
| **AI 用户插件** | 在「通用设置 → 用户插件开发说明」生成本机提示词，交由 Codex / Antigravity 等 Agent 自动打包安装 `.qbplugin` 网页工具，支持隔离存储与本地铃声提醒（详见 [插件开发文档](docs/plugins/v1/README.md)）。 |

---

## 安装与更新

### 方式一：下载源码发布版（推荐）

从 [Releases](https://github.com/fengyueyugu/quintbar/releases/latest) 下载最新的 `QuintBar-Source.zip`，解压进入目录后执行：

```sh
./build.sh && ./Scripts/install.sh
```

### 方式二：从 Git 源码构建

构建仅需 **Xcode 或 Command Line Tools（macOS 13+ SDK）** 与 **Python 3**；**Rust 1.85+** 为可选依赖（仅「触控板手势」需要，未安装时 `./build.sh` 会自动禁用手势模块并正常构建其余全部工具）。

```sh
git clone --branch main https://github.com/fengyueyugu/quintbar.git
cd quintbar
./build.sh && ./Scripts/install.sh
```

<details>
<summary>可选构建参数与本机持久签名</summary>

```sh
# 无需 Rust 构建（禁用触控板手势）
./build.sh --without-gestures

# 按需裁剪风扇控制或 Finder 扩展，或指定部署目标
./build.sh --min-macos 13.0 --without-fans --without-finder

# 严格模式（缺少可选工具链时直接报错退出）
./build.sh --strict

# 首次构建前配置本机持久签名，避免后续原地升级重复授权
python3 Scripts/local-signing.py setup
```

</details>

### 应用内在线更新

安装后可在工作台左下角点击当前版本号（如 `v0.1.0`）检查并执行应用内在线更新，或通过 [QuintBar-Upgrade.zip](https://github.com/fengyueyugu/quintbar/releases/latest/download/QuintBar-Upgrade.zip) 离线升级。

---

## 系统兼容性

运行支持 **macOS 13.0 (Ventura) – macOS 27**，同一套源码可在 **macOS 13 / 14 / 15 / 26 / 27 SDK** 上直接编译，无需升级到最新版 Xcode。可在工作台「通用设置 → 系统兼容与构建能力」查看本机运行态与各模块启用情况。

| macOS / SDK 版本 | 视觉与系统能力适配行为 |
| --- | --- |
| **macOS 27 (SDK 27)** | 完整支持全部功能，含原生 Liquid Glass、系统菜单栏双箭头联动与 WebKit 27 代理。 |
| **macOS 26 (SDK 26)** | 完整支持原生 Liquid Glass 与桌面跨空间迁移；菜单栏使用 QuintBar 图标及顶部备用入口。 |
| **macOS 14 – 15 (SDK 14 – 15)** | 自动回退为原生毛玻璃（`NSVisualEffectView` / `.regularMaterial`），保留 `SCScreenshotManager` 截图与全部核心工具。 |
| **macOS 13 (SDK 13)** | 自动回退为 `SCStream` 单帧截图、`NSEvent` 键盘导航与原生毛玻璃，其余工具正常运行。 |

---

## 权限边界

QuintBar 遵循**按需申请**原则，所有权限均在工作台「权限与签名」中显式触发：

- **屏幕录制**：仅用于屏幕截图、短录屏与屏幕 OCR。
- **辅助功能**：用于触控板手势、窗口汇聚、划词复制及读取其他应用菜单栏图标（状态栏图标本身无需该权限）。
- **Finder 扩展**：在「Finder 扩展 → 管理扩展」中按需开启。
- **风扇控制**：仅在发起限时增强散热时通过系统授权或 Touch ID 认证，不保存系统密码。

---

<details>
<summary>开发、验证与文档索引</summary>

- **全量门禁**：`./test.sh` 运行 Rust 状态机、SDK 编译矩阵、窗口汇聚、Finder 沙盒、手势回放、快捷键、划词（WebKit/Chrome）、截屏、版本递增、风扇与电源测试；`./build.sh` 产出 `build/QuintBar.zip`。
- **离线包安装**：`./Scripts/install.sh --from ./build/QuintBar.zip`
- **文档索引**：[架构设计](docs/ARCHITECTURE.md) · [在线更新与发布](docs/release/quintbar-online-update.md) · [插件开发文档](docs/plugins/v1/README.md) · [贡献指南](CONTRIBUTING.md) · [安全策略](SECURITY.md) · [更新日志](CHANGELOG.md)

</details>

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。欢迎通过 [Issues](https://github.com/fengyueyugu/quintbar/issues) 反馈兼容问题或功能建议，也欢迎阅读 [CONTRIBUTING.md](CONTRIBUTING.md) 参与共建。如果 QuintBar 为你省下了重复操作，欢迎点一颗 Star。
