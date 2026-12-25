<p align="center">
  <img src="docs/readme/app-icon.webp" alt="QuintBar 图标" width="88" height="88">
</p>

<h1 align="center">QuintBar</h1>

<p align="center">
  <strong>只留 macOS 最高频的 20% · The vital 20% for macOS</strong><br>
  在菜单栏找文件、改按键、截取弹窗、查看系统负载，回到工作台恢复整组窗口。
</p>

<p align="center">
  <a href="https://github.com/fengyueyugu/quintbar/releases/latest/download/QuintBar-Source.zip"><strong>下载最新源码</strong></a> ·
  <a href="#安装与更新">安装与更新</a> ·
  <a href="#核心能力">功能一览</a> ·
  <a href="#系统兼容性">系统兼容性</a> ·
  <a href="#权限边界">权限与隐私</a> ·
  <a href="https://github.com/fengyueyugu/quintbar/releases/latest">发行说明</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/readme/workbench-dark.webp">
    <img src="docs/readme/workbench-light.webp" width="940" alt="QuintBar 工作台。顶部启动截图、录屏或取字，下方继续处理上次截图、暂存架和项目桌面，侧栏可进入输入与系统工具">
  </picture><br>
  <sub>macOS 13 及以上 · 原生 SwiftUI 与 AppKit · 无需注册账号 · 图中的快捷键和工作区为自定义示例</sub>
</p>

## 核心能力

QuintBar 把常用工具放进一个原生 macOS 工作台。关掉主窗口，Dock 图标随之收起，工具继续驻留菜单栏。左键查看应用和监控，右键直接发起操作。

第一次打开，可以先试试**两个搜索框**。在工作台按 <kbd>⇧⌘K</kbd> 找应用、文件和项目，按 <kbd>⌘K</kbd> 找 QuintBar 的操作、设置和插件。两组按键默认在应用内生效，需要在其他应用里呼出时可另设全局快捷键。

| 你想做什么 | 从这里开始 |
| --- | --- |
| 找回只记得几个字的演示文稿 | [快捷工具](#快捷工具)里输入 `\季度 ppt`，按 ⌘Y 预览，回车在 Finder 中选中 |
| 外接键盘的 ⌥ 和 ⌘ 正好相反 | [键盘管理](#键盘管理)里选中那台键盘，一键互换左右两侧的按键 |
| 把几个操作变成一个按键 | [复杂修改](#键盘管理)里选 F1，依次添加组合键、等待和输入文字 |
| 图标被刘海挡住，或想查哪个进程正在写磁盘 | 点按[菜单栏图标](#菜单栏与系统监控)，切换应用范围或展开磁盘详情 |
| 给别人看一个松手就会消失的菜单 | 先打开菜单，再按[截图快捷键](#截图与录屏)，单击高亮区域 |
| 从网页摘一句话，或从图片里提取文字 | 用[屏幕划词](#屏幕划词)处理可选文本，用[离线 OCR](#屏幕取字与暂存架)处理图片 |
| 接上外屏后恢复项目桌面 | 在[窗口汇聚](#窗口汇聚与工作区)中保存布局，下次从工作台预览恢复 |
| 让一台妙控板/键盘稳定操控雷雳直连的另一台 Mac | 在两台 Mac 的「文件与设备 → 设备互联」启用[通用控制增强](#设备互联通用控制增强)，免配对联动亮屏与防断联保活 |

### 快捷工具

在工作台按 **⇧⌘K**，或右键点按菜单栏图标，选择「快捷工具」。首次搜文件时，在「输入 → 快捷工具」添加想搜索的文件夹。

<p align="center">
  <img src="docs/readme/quick-tools.webp" width="610" alt="快捷工具用反斜杠、季度和 ppt 筛选出三份 PowerPoint 文件，底部显示文件名与文件类型条件">
</p>

| 输入示例 | 可以做什么 |
| --- | --- |
| `Safari` 或 `AM` | 启动或切换应用。支持本地化名称和英文单词首字母，如 Activity Monitor |
| `\季度 ppt` | 同时匹配 `.ppt`、`.pptx` 和 `.pptm`。用 `\季度 .ppt` 只找指定扩展名 |
| `\市场 复盘 pdf` | 文件名包含两个关键词，顺序不限。还可以用 `word`、`excel`、`图片` 等类型 |
| `quintbar` | 在 `~/workspace` 的一级目录中找项目。回车用 Finder 打开，空格用 iTerm 打开 |
| `mute`、`lock`、`quit Safari` | 切换静音、锁屏或选择要退出的应用。18 条系统指令可逐条启用、改名和设置确认 |

**用键盘完成搜索**

输入时空格分词，↑ ↓ 选中结果后空格预览文件。按 ⌘1 至 ⌘9 直接选择对应行。在搜索词末尾按 → 或右键点结果打开更多操作，包括打开文件、复制路径和在 Finder 中显示。⌘R 刷新文件索引，⌘, 打开设置。

QuintBar 只为选定目录建立本机文件名和路径索引，不索引正文，不保存搜索历史。文件和项目可分别设置前缀。清空废纸篓、重启、强制退出等指令默认需要再次确认。[查看搜索语法和全部指令](docs/designs/002-quick-tools.md)

### 设备互联（通用控制增强）

打开「文件与设备 → 设备互联」，或右键菜单栏图标选择「设备互联」。键鼠移动、完整原生触控板多指手势，以及 2~3 块显示器的相对位置编排（含外接屏与笔记本自带内屏）完全使用 macOS 自带「通用控制」（在「系统设置 → 显示器 → 排列」中调整）；QuintBar 仅提供轻量有线伴侣与保活控制：

- **BLE 近邻防断联保活**：启用期间在两端周期性广播脉冲（默认每 8 秒广播 0.5 秒）并持续扫描（`AllowDuplicates`），缓解系统通用控制因 BLE 漏扫导致的 45 秒 `Device Lost` 断联，不读取任何键鼠内容。
- **雷雳自动发现与亮屏联动**：仅在 Thunderbolt Bridge（`bridge0`）链路本地网络上自动发现对端并建立加密伴侣通道（免填 IP、免配对码，只交换心跳、屏幕状态与唤醒信号）。一台 Mac 点亮并解锁后，自动经雷雳唤醒对端屏幕（临时 5 秒 `kIOPMUserActiveLocal`，不改常驻休眠策略）。
- **主控端一键断开 / 恢复连接**：仅在主控端提供「一键断开（带走设备前）」，通过 `ByHost/com.apple.universalcontrol` 与系统 Darwin 通知临时关闭本机通用控制并暂停保活（不改动系统蓝牙，不影响无线键鼠或耳机）；回来点击「恢复连接」即恢复通用控制并唤醒对端屏幕。
- **零钥匙串弹窗**：本地设备标识保存在 `~/Library/Application Support/QuintBar/CrossScreen`（`0700`/`0600`），重装或升级不触发钥匙串密码框。详见[实现与验证记录](docs/designs/003-dual-mac-crossscreen.md)。

### 键盘管理

打开「输入 → 键盘管理」，选择自动识别的键盘或「所有键盘」。保存规则后，打开右上角总开关，按提示允许辅助功能。断开外接键盘后仍能编辑它的规则。

- **简单修改**把一个键映射到另一个键，可同时添加反向映射。「一键互换」一次处理左右两侧的 Option 与 Command。之后录入快捷键时，QuintBar 会按改键后的含义记录。
- **复杂修改**把单个按键变成最多 16 步操作。组合键可以直接录入，也可以手动选择。用上下箭头调整顺序，在步骤之间插入 50 到 5000 毫秒的等待，还能限定生效应用。整个过程无需写脚本。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/readme/keyboard-dark.webp">
    <img src="docs/readme/keyboard-light.webp" width="536" alt="复杂修改编辑器。只在 Safari 中单按 F1，发送 ⌘L，等待 250 毫秒，然后输入已脱敏的示例地址">
  </picture><br>
  <sub>单按 F1 选中 Safari 地址栏，等待 250 毫秒后填入地址。是否按回车由你决定。</sub>
</p>

**先用样本试按**

给 F12 添加「输入文字」，保存后开启「试按文字」，再切换到其他应用的普通文本框。此时含文字的规则只输入 `QuintBar-Test`，跳过原有步骤。试按状态跨重启保留，点「退出试按」恢复。

- 在其他应用中单按触发键，复杂修改优先于简单修改，同类规则优先匹配指定键盘。长按只执行一次。若 F1 控制亮度，可试用 Fn + F1。
- 文字按字符输入，支持中文和 emoji，不借用剪贴板。按键输入和预览不访问钥匙串。保存后仅显示首尾字符，如 `h********g`，一两个字符全部隐藏。配置导出不包含键盘规则。
- **锁屏和 macOS 安全输入期间暂停**。规则能限定应用，无法识别具体网站。请先核对输入位置，密码建议使用系统自动填充。

**从旧版升级**。若之前用 F12 输入文字，打开「键盘管理」，点「重新录入 F12」，在空白输入框里填入文字并保存。触发键、应用范围和步骤会保留。旧的钥匙串条目不会被读取、迁移或删除。

每条规则的文字在本机加密存放。密钥和密文是当前账户下的两个独立文件，能同时读取两者的程序可以还原内容。

[查看按键范围、设备识别和试按说明](docs/designs/001-keyboard-management.md)

### 菜单栏与系统监控

左键点按 QuintBar 图标，找回被刘海挡住或挤出屏幕的应用。每块屏幕可分别选「仅被遮挡」或「全部用户应用」，自动过滤系统图标。没有匹配项时清单会收起，右上角始终保留工作台入口。

在「文件与设备 → 系统监控」打开「启用系统监控」后，应用清单和实时指标会出现在同一面板。可以交换上下顺序，把监控折叠成一行摘要，或在「顶部菜单栏」用实时指标替换图标。监控默认关闭。

**只采集正在看的指标**。打开面板或查看系统监控页时立即刷新，之后每 3 秒更新一次。收起后每 30 秒只更新顶部选中的指标。顶部保留普通图标时暂停常规采集。进程排行只在详情打开时读取，正在执行的散热保护独立运行。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/readme/monitor-dark.webp">
    <img src="docs/readme/monitor-light.webp" width="918" alt="菜单栏面板同时显示用户应用、CPU、磁盘、内存、风扇温度和网络，右侧展开磁盘读写趋势与进程排行">
  </picture><br>
  <sub>点按磁盘卡片查看启动盘读写趋势和各进程的读写速率。应用、进程与读数均为演示数据。</sub>
</p>

- **随时看一眼**。菜单栏可组合网速、CPU、内存、磁盘、温度与转速。单行或双行显示，列宽不随数值跳动。双行网速上排上传，下排下载。
- **定位高负载**。点按 CPU、内存、网络或磁盘卡片打开详情。在趋势图上移动查看历史值，指针移到排行上暂停刷新。再点同一卡片或按 Esc 关闭。
- **区分磁盘容量和读写活动**。概览读取系统卷容量，无需遍历文件夹。详情显示启动盘读写、硬件可提供的 SMART 状态、寿命用量和温度。下方按进程在所有磁盘的读写速率合计排序，可选前 5 或前 10。
- **常用操作就近完成**。右键替换或恢复五个应用与文件夹入口。下排可切换省电模式、合盖不眠、保持亮屏和程序坞自动隐藏，也可锁屏或启动屏保。
- **风扇管理**。并排查看芯片温度与风扇转速。在支持的机型上可限时增强散热，查看调节前后的温差，或提前交还系统控制。默认逐次请求系统授权，也可选择 Touch ID 或记住授权。[查看机型限制和授权方式](Fans/README.md#风扇授权)

### 截图与录屏

**菜单、弹窗和 QuintBar 自己都能截。** 在「屏幕截图」选择「选区」。展开下拉菜单或子菜单后再按截图快捷键，画面会先保留下来。也可以设置 3、5 或 10 秒延时，在倒计时内展开菜单。

<p align="center">
  <img src="docs/readme/menu-capture.webp" width="41%" alt="菜单自动高亮，可单击截取完整下拉菜单">
  <img src="docs/readme/dialog-capture.webp" width="50%" alt="只高亮导出项目对话框，外层窗口留在选区之外"><br>
  <sub>单击选中高亮的菜单、弹窗、窗口或桌面，直接拖动则自由框选。</sub>
</p>

- **截取自己的设置**。截图默认保留工作台与设置弹窗，截图工具栏不会入镜。想自动隐藏，在「屏幕截图 → 截取方式」打开「截图时隐藏 QuintBar 窗口」。录屏和框选取字仍会隐藏工作台。
- **标注与交付**。用箭头、形状、文字、步骤序号或实心遮盖标注。按 Return 复制，⌘S 保存，⌘P 钉在桌面，⌘J 放入暂存架。钉图与入架保留原剪贴板内容。也能把结果卡拖到 Finder 或浏览器上传区。
- **继续编辑**。工作台保留本次会话的上次截图。大图交付后会尝试在后台无损压缩可编辑底图，保留标注与已经遮盖的像素，不为此额外写入截图文件。
- **滚动长截图**。选定区域后手动滚动，QuintBar 自动拼接。要对比修改前后，可重复上次选区。
- **短录屏**。框选单块屏幕上的区域，录制最长 60 秒的无声视频。拖动两端裁剪，保存或直接拖出 MP4，也可在本次会话中稍后继续剪辑。

### 屏幕取字与暂存架

对图片、视频画面或无法选择的文字，框选区域后用 **本机中英文 OCR** 识别。可直接修改结果，按 Return 复制并返回原应用，或按 ⌘Return 把截图和文字一起放入暂存架。

<p align="center">
  <img src="docs/readme/ocr-result.webp" width="480" alt="本机 OCR 识别中英文问题描述，可在复制前直接修改结果">
</p>

暂存架只收纳你主动放进去的截图、OCR 文字和 Finder 文件引用，最多 20 项、合计 128 MiB。关窗后收成屏幕右侧的计数标签，重启后可继续使用。空格预览，按住 ⌘ 多选拖出。清空暂存架不会删除 Finder 原文件。

### 屏幕划词

拖选、双击或用键盘选中文字，在指针附近就能操作。七个按钮可独立开关，可选仅图标或图文模式，限定划选方向和浮层停留时间。

<p align="center">
  <img src="docs/readme/selection.webp" width="480" alt="屏幕划词浮层提供复制、剪切、搜索、粘贴、链接、词典和终端，右侧还有应用规则菜单">
</p>

- **复制、剪切、粘贴**直接处理选区。只能使用原生复制的界面会退回只显示复制。密码与受保护控件自动跳过。
- **搜索、链接、词典**分别使用所选搜索引擎、默认浏览器和系统词典。搜索可选 Google、Bing 或百度，打开链接只取选区中的第一个 HTTP(S) 地址。
- **终端**把单行文字填入新的 iTerm 窗口，留给你检查并手动按回车。点击浮层「…」可为当前应用暂停一小时，或改成仅按住 ⌥ 时显示。

### 快捷键查询与触控板手势

- **快捷键查询**先列出 QuintBar 已配置的全局快捷键和应用内快捷键。录入组合键后，才检查系统快捷键、运行中应用的菜单和可读取的应用配置。可切换「运行中」或「全部应用」，查看系统热键、文本编辑绑定、Xcode、VS Code 和 Electron 应用等来源。结果会区分本机绑定、应用声明与历史参考。通过「当前应用速查」可直接搜索前台应用菜单。
- **触控板手势**支持双指到五指轻点、双击、TipTap 和滑动等 25 种手势。「测试手势」提供示范和三次跟练。可按全局或指定应用绑定 11 项内置操作、35 个快捷键预设或自己录入的组合键，例如用手势呼出快捷工具。
- **鼠标快捷菜单**在松开鼠标按键后，4 秒内往返晃动 6 次即可在指针旁发起截图、录屏或取字。可在「通用设置 → 快捷操作」关闭。

### 窗口汇聚与工作区

把浏览器、编辑器和终端存成「开发」工作区。下次接上显示器时，先看目标屏幕和布局预览，选择要启动的应用，再确认恢复。恢复后的 30 秒内可撤销位置调整，手动移动过的窗口会跳过。

<p align="center">
  <img src="docs/readme/workspace-restore.webp" width="660" alt="恢复工作区前对比窗口当前和目标布局，逐个确认是否启动应用">
</p>

- **分组和平铺**支持最大化、左右两栏或三栏、上下两行、四等分与自定义区域，分割线可拖动。按显示器组合记住分组，避开程序坞和菜单栏。
- **快速加组**。拖住窗口标题栏，2.6 秒内往返晃动 3 次即可加入已有分组。应用重开后可自动回到之前的组和分区。
- **顶部切换条**可横向拖动，双击抓手回到中央。每块屏幕单独记住位置，方便避开常用标签页。

### Finder、显示器与电源

| 模块 | 日常用途 |
| --- | --- |
| Finder 扩展 | 右键新建 Word、Excel、PowerPoint、Markdown 或代码文件，复制路径或 URL，用终端、iTerm 或 VS Code 打开。菜单可平铺或合并，批量复制和移动支持查看结果与重试 |
| 显示器清晰放大 | 为已验证的 MSI MD342CQP 提供 3440 × 1440 原生模式和 2580 × 1080 的 2× HiDPI 模式，优先选择不高于 120 Hz 的可用刷新率 |
| 电源与休眠 | 出行前排查阻止休眠的应用。长任务可选服务器常驻、自动熄屏、黑屏或合盖运行，按设置在拔电或低电量时回退。菜单栏临时保持亮屏会在退出后解除 |
| 配置迁移 | 把工作区、窗口分组、手势、快捷键、截图和 Finder 常用配置导出为 JSON，导入前预览，失败时回滚。文件索引和键盘规则留在原机 |

### 自定义插件

从「通用设置 → 用户插件开发说明」生成提示词，让 Codex 等本机开发工具制作并打包 `.qbplugin`。安装后从侧栏或 **⌘K** 打开，可置顶、停用和卸载。插件拥有独立的本机存储，提醒类插件可选 MP3、M4A、WAV、AIFF 或 CAF 铃声。

试试 [灵感配色](docs/plugins/v1/examples/palette/) 或 [上课铃](docs/plugins/v1/examples/class-bell/)，也可从[插件开发说明](docs/plugins/v1/README.md)开始制作自己的工具。

## 安装与更新

GitHub Releases 提供**带构建来源证明的源码包**，需要在 Mac 上编译。应用最低运行系统为 macOS 13。构建需要 Xcode 或 Command Line Tools 和 Python 3，建议使用随工具链提供的 macOS 15.4 或更新版本 SDK。触控板手势另需 Rust 1.85 或更新版本，缺少 Rust 时构建会自动跳过手势模块。

### 首次安装

1. 下载 [QuintBar-Source.zip](https://github.com/fengyueyugu/quintbar/releases/latest/download/QuintBar-Source.zip)，解压后在终端进入 `quintbar` 目录。
2. 准备长期使用时，建议先运行 `python3 Scripts/local-signing.py setup`，创建本机专用签名，供后续升级复用。
3. 执行以下命令。安装脚本会验证应用签名，默认安装到 `~/Applications/QuintBar.app` 并打开工作台。

```sh
./build.sh && ./Scripts/install.sh
```

<details>
<summary>从 Git 构建，或按需裁剪模块</summary>

```sh
git clone --branch main https://github.com/fengyueyugu/quintbar.git
cd quintbar
./build.sh && ./Scripts/install.sh
```

构建时可将上面的 `./build.sh` 换成以下任一种形式。请保留完整 Git 历史，版本脚本需要读取第一父链。

```sh
# 跳过触控板手势
./build.sh --without-gestures

# 指定最低系统版本，并跳过风扇控制和 Finder 扩展
./build.sh --min-macos 13.0 --without-fans --without-finder

# 缺少可选工具链时停止构建
./build.sh --strict
```

构建产物为 `build/QuintBar.zip`。可以用 `./Scripts/install.sh --check` 预检，用 `./Scripts/install.sh --from ./build/QuintBar.zip` 安装已构建的应用包。

</details>

### 升级已有应用

请沿用原安装位置。`~/Applications` 是当前用户的应用目录，`/Applications` 是系统的应用目录。如果旧版只在菜单栏运行，手动原地升级后会回到菜单栏。点按图标，在面板右上角即可打开工作台。

| 目前的安装位置 | 升级方式 |
| --- | --- |
| `~/Applications/QuintBar.app` | 点工作台左下角版本号，检查并执行在线更新。旧版无法检查时，退出应用，下载并解压 [QuintBar-Upgrade.zip](https://github.com/fengyueyugu/quintbar/releases/latest/download/QuintBar-Upgrade.zip)，在解压目录运行 `bash QuintBar-Upgrade.command` |
| `/Applications/QuintBar.app` | 下载新版源码，进入解压目录，按下方命令原地升级，避免在用户目录生成第二份副本 |

```sh
# 仅用于原来就安装在 /Applications 的副本
./build.sh && QUINTBAR_INSTALL_ROOT=/Applications ./Scripts/install.sh
```

在线更新和升级助手都需要访问 GitHub 与 Sigstore，通过来源验证后在本机编译。手动升级前请保留原签名身份。安装器会阻止不同的临时签名相互覆盖，首次从临时签名迁移到持久签名时，macOS 可能要求重新授权。

<details>
<summary>检查本机签名与权限</summary>

```sh
# 验证已有的本机持久签名
python3 Scripts/local-signing.py verify

# 根据实际安装位置选择其中一条
./Scripts/access-status.sh ~/Applications/QuintBar.app
./Scripts/access-status.sh /Applications/QuintBar.app
```

如果系统设置里的权限开关已打开，检测仍未通过，请确认授权的是正在运行的那份应用。必要时仅在对应权限中移除并重新添加该副本，再退出并重新打开。

</details>

## 系统兼容性

在「通用设置 → 系统兼容与构建能力」可查看当前系统、编译 SDK 和已启用的模块。新系统特性同时取决于运行系统和构建时的 SDK。

| macOS | 界面与系统能力 |
| --- | --- |
| 13 Ventura | 原生毛玻璃，使用 SCStream 获取单帧截图 |
| 14、15 | 支持 SCScreenshotManager，保留兼容路径 |
| 26 | 支持 Liquid Glass，菜单栏可使用 QuintBar 图标和顶部备用入口 |
| 27 | 可在「状态栏图标」设置中接管系统菜单栏双箭头 |

如果使用 macOS 15 SDK 编译 0.2.30 时遇到 `MonitorDesign.swift` 的 `ambiguous use of operator '+'` 报错，请使用 [0.2.31 或更新版本的源码](https://github.com/fengyueyugu/quintbar/releases/latest)重新构建。给旧系统构建时，使用 `--min-macos 13.0` 设置部署目标，保留编译器配套的 SDK。手动混用新编译器和旧 SDK 可能导致 SwiftUI 导入失败。

## 权限边界

工作台提供「权限与签名」检查入口。可先启用需要的工具，按系统提示授权。

| 权限或数据 | 使用场景 |
| --- | --- |
| 屏幕录制 | 截图、短录屏、框选取字，以及双机跨屏中仅在被请求时的远端画面回传。OCR 在本机完成 |
| 辅助功能 | 窗口调整、手势、改键与快捷输入、屏幕划词、读取应用菜单或状态栏图标、快捷工具锁屏，以及双机跨屏的主机捕获/被控端注入 |
| 蓝牙 | 仅在启用「通用控制保活」时广播和扫描 QuintBar 保活服务，不读取键鼠内容 |
| 文件与文件夹 | 快捷工具只索引选择的文件夹。移除全部搜索目录时删除索引。Finder 右键功能可在「Finder 扩展」中管理 |
| 自动化 | 控制 Finder、系统事件或 iTerm 时可能提示。例如清空废纸篓、注销、重启、切换程序坞自动隐藏或向终端填入文字 |
| 网络与系统监控 | 划词搜索会把选中文字交给所选搜索引擎。监控读取网络流量计数和本机接口地址，进程排行仅在打开详情时采样 |
| 管理员授权 | 合盖不眠、切换省电模式、释放文件缓存、安装显示器配置和风扇控制等操作按需申请。释放缓存只清理可回收文件缓存。省电模式只改变当前供电方式，退出后仍生效 |

## 开发与反馈

- 运行 `./test.sh` 检查核心模块与 SDK 兼容分支，运行 `bash Scripts/verify-workflows.sh` 验证截图、OCR、录屏、工作区等流程。
- [系统架构](docs/ARCHITECTURE.md) · [功能设计索引](docs/designs/SITEMAP.md) · [源码发布与更新](docs/release/quintbar-online-update.md) · [更新日志](CHANGELOG.md)
- [提交问题或建议](https://github.com/fengyueyugu/quintbar/issues) · [贡献指南](CONTRIBUTING.md) · [安全策略](SECURITY.md) · [MIT 许可证](LICENSE)
