### 减少关窗后的占用

主程序启用 macOS 的节省内存分配选项，减少打开工作台和监控后留下的空闲内存。该选择仅针对 QuintBar 主程序。

### 截图与日常操作

带标注或阴影的大图交付后，会在后台尝试无损压缩可编辑底图，保留已经覆盖的像素和可编辑标注。关掉结果卡时释放其视图。日常单向移动鼠标时会跳过多余的晃动计算。

### 快捷输入改用本机加密文件

按 F12、查看预览或编辑键盘文字时不再访问钥匙串。**原有文字需要重新录入一次。** 在「输入 → 键盘管理」点击「重新录入 F12」或对应的按键按钮，填入文字并保存。原按键、步骤和应用范围保留，旧钥匙串条目保持不动。

密钥和密文分别保存在当前账户下，能够读取两者的本机程序仍可还原内容。重要密码建议使用系统自动填充。

### 降低常驻占用

查看监控面板时立即刷新，之后每 3 秒更新。收起后每 30 秒只采集顶部显示的指标，使用普通图标时暂停常规采集。修复风扇连续读数时的内存增长，并在收起面板后释放显示资源。散热保护、键盘映射和快捷输入保持独立运行。

### 构建兼容性修复

已包含 0.2.31 的兼容性修复。如果编译 0.2.30 时在 `MonitorDesign.swift` 遇到 `ambiguous use of operator '+'`，请使用本页的新版源码重新构建。

### 功能亮点

- **⇧⌘K 快捷工具**。在工作台搜应用、文件、`~/workspace` 下的项目和 18 条系统指令。先选文件夹，输入 `\季度 ppt` 找演示文稿，按 ⌘Y 预览，回车在 Finder 中定位。
- **按键映射与多步操作**。选一把键盘互换 Option 和 Command，或把组合键、等待和输入文字排成一条规则。例如只在 Safari 中按 F1，定位地址栏并填入常用地址。可先用固定样本试按，保存的文字在界面脱敏。锁屏和系统安全输入期间暂停。
- **菜单栏与系统监控**。按显示器找回被遮挡的应用。开启监控后，点按卡片查看趋势和进程排行。磁盘详情显示启动盘读写、可用的 SMART 信息，以及所有磁盘上读写最活跃的 5 或 10 个进程。可自定义五个快捷入口，按需管理亮屏、休眠和散热。
- **截图、划词与快捷键查询**。选区可直接吸附下拉菜单、子菜单和弹窗，默认能截取 QuintBar 自身。屏幕划词提供复制、剪切、搜索、粘贴、链接、词典和终端。快捷键查询先展示本应用的绑定，录入组合键后再检查外部占用。

[查看完整功能图解](https://github.com/fengyueyugu/quintbar#核心能力) · [键盘规则示例](https://github.com/fengyueyugu/quintbar/blob/main/docs/designs/001-keyboard-management.md) · [快捷工具指令表](https://github.com/fengyueyugu/quintbar/blob/main/docs/designs/002-quick-tools.md)

### 下载与升级

这是带 GitHub 构建来源证明的**源码版**。请在 macOS 13 或更新版本上准备 Xcode 或 Command Line Tools 和 Python 3。触控板手势另需 Rust 1.85 或更新版本，缺少 Rust 时其余模块仍可构建。

- **首次安装**请下载本页附件 `QuintBar-Source.zip`，解压后在终端进入 `quintbar` 目录。建议首次构建前运行 `python3 Scripts/local-signing.py setup` 配置本机持久签名。执行 `./build.sh && ./Scripts/install.sh` 安装到 `~/Applications`。
- **已安装在 `~/Applications`** 的本地源码版可点击工作台左下角版本号检查更新。旧版无法检查时，退出应用，解压 `QuintBar-Upgrade.zip` 并运行 `bash QuintBar-Upgrade.command`。两种在线更新方式都需要访问 GitHub 和 Sigstore。
- **已安装在 `/Applications`** 的用户请在新源码目录中运行 `./build.sh && QUINTBAR_INSTALL_ROOT=/Applications ./Scripts/install.sh`，沿用原位置和签名。首次从临时签名迁移时，macOS 可能要求重新授权。

[详细安装与权限检查](https://github.com/fengyueyugu/quintbar#安装与更新) · [历史更新](https://github.com/fengyueyugu/quintbar/blob/main/CHANGELOG.md)
