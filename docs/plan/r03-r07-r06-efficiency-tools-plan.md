# QuintBar 单机高频效率工具（R03 → R07 → R06）分阶段开发计划

> **计划编号**：`r03-r07-r06-efficiency-tools-plan`<br>
> **基线版本**：`v0.2.58`（`main @ bef87eb`） · **最低系统兼容**：macOS 13.0 – macOS 27<br>
> **需求依据**：[待完善功能备忘录（R03 / R07 / R06）](../todo/README.md) · [系统架构](../ARCHITECTURE.md)<br>
> **配套台账**：[JSON 状态台账](r03-r07-r06-efficiency-tools-plan-task-status.json) · [可视化 HTML 看板](r03-r07-r06-efficiency-tools-plan.html)

<!-- TASK_STATUS_START -->
## 1. 工作项进度总表（全景台账）

| 工作项 | 优先级 | 状态 | 预计总耗时（AI 工时） | 实际耗时 | 已完成/总任务 | 完成进度 | 验收依据或备注 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **总计（全计划汇总）** | **P0** | **已完成** | **4.85 h** | **0.61 h** | **10/10** | **100.0%** | 仅统计 10 个末级叶子任务；每项完成后执行 `./test.sh` 全门禁 |
| **P1 阶段一：R03 剪贴板历史（Clipboard History）** | **P0** | **已完成** | **1.70 h** | **0.23 h** | **3/3** | **100.0%** | 最高频刚需；本机 0700/0600 AES-GCM 加密持久化，零 Keychain 弹窗 |
| ↳ `T1.1` R03 本机 AES-GCM 加密存储、容量淘汰与隐私过滤引擎 | P0 | 已完成 | 0.60 h | 0.09 h | 1/1 | 100.0% | PASS: bash Clipboard/Tests/run.sh（38+ 项加密/0700权限/保密跳过/防环/FIFO淘汰断言 0 失败） |
| ↳ `T1.2` R03 全局呼出历史悬浮窗、可选自动粘贴与工作台设置页 | P0 | 已完成 | 0.65 h | 0.05 h | 1/1 | 100.0% | PASS: bash Clipboard/Tests/run.sh（55+ 项存储/回放/无障碍降级/退出清空与离屏 UI 断言 0 失败） |
| ↳ `T1.3` R03 宿主壳层、全局热键/手势命令与便携配置隔离接入 | P0 | 已完成 | 0.45 h | 0.09 h | 1/1 | 100.0% | PASS: 5 档模拟 SDK (13–27) + 全裁剪 -warnings-as-errors + Clipboard/Shortcuts/ConfigMigration/GestureBindings 全绿 |
| **P2 阶段二：R07 本地图片压缩与格式转换（Image Tools）** | **P0** | **已完成** | **1.55 h** | **0.32 h** | **3/3** | **100.0%** | 纯离线 ImageIO 动态格式矩阵，默认剥离 GPS 并输出副本，三入口联动 |
| ↳ `T2.1` R07 ImageIO 离线编解码、动态格式矩阵、EXIF/GPS 脱敏与副本输出核心 | P0 | 已完成 | 0.60 h | 0.05 h | 1/1 | 100.0% | PASS: bash ImageTools/Tests/run.sh（动态格式探测/GPS剥离/EXIF方向校正/透明底色合成/动图保护/lstat防符号链接 0 失败） |
| ↳ `T2.2` R07 批量拖拽对比预览工作台视图与体积预估防抖控制器 | P0 | 已完成 | 0.50 h | 0.03 h | 1/1 | 100.0% | PASS: bash ImageTools/Tests/run.sh（26+ 项编解码/GPS脱敏/防抖预估/有界并发错误隔离与离屏 UI 断言 0 失败） |
| ↳ `T2.3` R07 Finder 右键菜单、快捷工具（⇧⌘K）与工作台三入口联动 | P0 | 已完成 | 0.45 h | 0.24 h | 1/1 | 100.0% | PASS: Finder 4 套扩展测试 + QuickTools 内置工具与图片二级菜单 + --without-finder 裁剪编译全绿 |
| **P3 阶段三：R06 本机应用卸载与残留管理（App Uninstaller）** | **P1** | **已完成** | **1.60 h** | **0.06 h** | **4/4** | **100.0%** | 强安全护栏：SIP/系统/自身保护、精确 Bundle ID 关联残留默认不勾选、统一进废纸篓 |
| ↳ `T3.1` R06 本机应用扫描去重、体积/最近使用时间采集与系统保护分级 | P1 | 已完成 | 0.50 h | 0.01 h | 1/1 | 100.0% | PASS: bash AppUninstaller/Tests/run.sh（应用扫描去重、体积统计、Spotlight日期读取与系统/SIP/自身保护分级通过） |
| ↳ `T3.2` R06 精确 Bundle ID 关联残留发现引擎与防误删路径护栏 | P1 | 已完成 | 0.45 h | 0.01 h | 1/1 | 100.0% | PASS: bash AppUninstaller/Tests/run.sh（9 类 ~/Library 白名单、默认不勾选、符号链接指向 ~/Documents 拦截、Google 共享根拦截通过） |
| ↳ `T3.3` R06 运行态检测、身份二次核验与废纸篓可恢复卸载执行器 | P1 | 已完成 | 0.35 h | 0.01 h | 1/1 | 100.0% | PASS: bash AppUninstaller/Tests/run.sh（运行态拦截、TOCTOU 身份复核、零 removeItem 强制进废纸篓 25 项断言 0 失败） |
| ↳ `T3.4` R06 工作台卸载管理界面、多维排序筛选与文档/回归总验收 | P1 | 已完成 | 0.30 h | 0.03 h | 1/1 | 100.0% | PASS: 全部 27 套回归门禁 + 独立安全审校 8 项加固回归（Clipboard 63项 / ImageTools 27项 / AppUninstaller 37项 0 失败）+ ./build.sh v0.2.59 生产签名打包通过 |
<!-- TASK_STATUS_END -->

---

## 2. 已拍板产品决策基线（2026-12-27）

| 决策编号 | 决策主题 | 用户确认结论 | 架构与边界约束 |
| --- | --- | --- | --- |
| **A1** | 推进方式与顺序 | 先产出 `R03 → R07 → R06` 分阶段计划，确认后逐项开发 | 每个阶段独立成顶层模块目录（`Clipboard/`、`ImageTools/`、`AppUninstaller/`），每完成一个叶子任务跑通 `./test.sh` 并增量提交 |
| **A2** | `R03` 存储与粘贴策略 | 本机加密落盘跨重启保留（默认 `100` 条 / `128 MiB`），提供「退出时清空」与「选中后自动粘贴」独立开关 | 沿用 `KeyboardFileStorage` 同款 `0700`/`0600` + `AES.GCM` 本地文件加密，**零 Keychain 访问**；剪贴板数据绝不写入 `UserDefaults` 或便携配置导出 |
| **A3** | `R07` 入口与隐私默认 | 工作台批量面板 + Finder 右键动作 + 快捷工具（`⇧⌘K`）三入口联动；默认移除 GPS 元数据并输出副本 | 输出格式矩阵由运行时 `CGImageDestinationCopyTypeIdentifiers()` 动态决定；默认绝不覆盖原文件 |
| **A4** | `R06` 卸载与残留边界 | `.app` 移入废纸篓 + 精确 `CFBundleIdentifier` 关联数据列表（默认不勾选，确认后一并移入废纸篓） | 严禁物理 `removeItem`、严禁静默提权管理员、严禁扫描/删除用户文档目录或共享供应商根目录 |

---

## 3. 架构演进与依赖可视化

### 3.1 原子任务优先级与依赖 DAG

```mermaid
flowchart LR
    classDef p0 fill:#EFF6FF,stroke:#2563EB,stroke-width:2px,color:#1E3A8A;
    classDef p1 fill:#FEF3C7,stroke:#D97706,stroke-width:2px,color:#78350F;
    classDef done fill:#ECFDF5,stroke:#10B981,stroke-width:2px,color:#065F46;
    classDef gate fill:#F3E8FF,stroke:#7C3AED,stroke-width:2px,color:#4C1D95;

    subgraph S1["阶段一：R03 剪贴板历史 (1.70 h)"]
        T1_1["T1.1 加密存储与隐私过滤 (P0 · 0.60h)"]:::p0
        T1_2["T1.2 历史浮窗与自动粘贴 (P0 · 0.65h)"]:::p0
        T1_3["T1.3 壳层/热键与配置隔离 (P0 · 0.45h)"]:::p0
        T1_1 --> T1_2 --> T1_3
    end

    subgraph S2["阶段二：R07 图片压缩转换 (1.55 h)"]
        T2_1["T2.1 ImageIO 编解码与 GPS 脱敏 (P0 · 0.60h)"]:::p0
        T2_2["T2.2 批量对比预览与防抖预估 (P0 · 0.50h)"]:::p0
        T2_3["T2.3 Finder/快捷工具/工作台三入口 (P0 · 0.45h)"]:::p0
        T2_1 --> T2_2 --> T2_3
    end

    subgraph S3["阶段三：R06 应用卸载 (1.60 h)"]
        T3_1["T3.1 应用去重扫描与保护分级 (P1 · 0.50h)"]:::p1
        T3_2["T3.2 精确 BundleID 残留与路径护栏 (P1 · 0.45h)"]:::p1
        T3_3["T3.3 防 TOCTOU 复核与废纸篓执行器 (P1 · 0.35h)"]:::p1
        T3_4["T3.4 卸载工作台界面与总回归 (P1 · 0.30h)"]:::p1
        T3_1 --> T3_2 --> T3_3 --> T3_4
    end

    G["全量门禁 ./test.sh (5 档模拟 SDK + 裁剪编译)"]:::gate

    T1_3 --> T2_3
    T2_3 --> T3_4
    T1_3 -.-> G
    T2_3 -.-> G
    T3_4 --> G
```

### 3.2 R03 剪贴板捕获、保密跳过与安全回放时序

```mermaid
sequenceDiagram
    autonumber
    participant PB as "NSPasteboard.general"
    participant Mon as "ClipboardMonitor"
    participant Store as "ClipboardCryptoStore (0700/0600 AES-GCM)"
    participant Panel as "ClipboardPanel (NSPanel)"
    participant AX as "AutoPaste (CGEvent ⌘V)"

    loop 仅 enabled && !paused 时每 350ms 检查 changeCount
        Mon->>PB: 读取 changeCount (无变化直接 O(1) 返回)
        alt changeCount 递增
            Mon->>PB: 检查 pasteboardItems 类型集合
            alt 命中 Concealed / Transient / AutoGenerated / ReplayMarker / 排除应用
                Mon-->>Mon: 静默丢弃（不读载荷、不记日志）
            else 合法文本 / 图片 / 文件 URL
                Mon->>Store: 提取摘要 + 生成缩略图 + AES.GCM 原子加密落盘
                Store-->>Store: 校验 100 条 & 128 MiB 上限，超限 FIFO 淘汰最旧非固定项
            end
        end
    end

    Panel->>Store: 用户按热键呼出，解密索引展示并支持关键词过滤
    Panel->>PB: 用户回车选中 → 写入内容 + 附加 ReplayMarker 防循环入库
    alt autoPaste == true 且 AXIsProcessTrusted() 且 !IsSecureEventInputEnabled()
        Panel->>AX: 隐藏浮窗归还焦点后投递 ⌘V
    else 未开自动粘贴 / 未授辅助功能 / 处于密码安全输入态
        Panel-->>Panel: 仅写回系统剪贴板并在面板底部展示非侵入状态提示
    end
```

### 3.3 R06 应用卸载安全状态流转

```mermaid
stateDiagram-v2
    [*] --> Scanning: "打开应用卸载页 / 手动刷新"
    Scanning --> Ready: "去重完成并标记受保护项 (/System, SIP, QuintBar 自身)"
    Ready --> InspectingResiduals: "用户选中可卸载第三方 .app"
    InspectingResiduals --> Confirming: "展示 .app 大小 + 9 类 ~/Library 精确残留 (默认全不勾选)"
    Confirming --> PrecheckRunning: "用户逐项勾选并点击移入废纸篓"
    PrecheckRunning --> PromptQuitApp: "检测到 NSRunningApplication 存活"
    PromptQuitApp --> PrecheckIdentity: "用户确认正常退出且进程已终止"
    PromptQuitApp --> Ready: "用户取消或跳过"
    PrecheckRunning --> PrecheckIdentity: "目标未运行"
    PrecheckIdentity --> Blocked: "lstat 发现符号链接替换或 BundleID 不一致"
    PrecheckIdentity --> Recycling: "身份复核通过 → NSWorkspace.recycle 移入废纸篓"
    Recycling --> Completed: "汇报已移入废纸篓项与失败项（支持 Finder 放回原处）"
```

---

## 4. 原子任务零歧义实施规范

### 阶段一：R03 剪贴板历史（`Clipboard/`）

#### `T1.1` R03 本机 AES-GCM 加密存储、容量淘汰与隐私过滤引擎

1. **精确目标文件**：
   - 新建 `Clipboard/ClipboardTypes.swift`
   - 新建 `Clipboard/ClipboardCryptoStore.swift`（参考 `Keyboard/KeyboardFileStorage.swift` 第 `19–127` 行 `openat`/`O_NOFOLLOW`/`renameatx_np`/`AES.GCM` 模式）
   - 新建 `Clipboard/ClipboardMonitor.swift`
   - 新建 `Clipboard/Tests/main.swift`、`Clipboard/Tests/run.sh`
2. **现状病灶 / 缺口分析**：
   - 现有 `App/Shelf/ShelfStore.swift`（第 `1–90` 行）定位为**手动收纳最多 20 项的暂存工作区**，明文存放在本地目录且不会监听剪贴板；若混用会破坏暂存架语义，且历史剪贴板常含敏感文本，不能明文落盘或访问 Keychain（避免自签重装 `CDHash` 变化弹密码框）。
3. **零歧义实施步骤**：
   - **数据模型（`ClipboardTypes.swift`）**：
     - `enum ClipboardPayloadKind: String, Codable, Sendable { case text, image, fileURLs }`
     - `struct ClipboardItemSummary: Codable, Equatable, Identifiable, Sendable`：`id: UUID`、`createdAt: Date`、`kind: ClipboardPayloadKind`、`previewText: String`（最多 240 字符，仅存于加密索引内）、`byteCount: Int`、`imagePixelWidth: Int?`、`imagePixelHeight: Int?`、`sourceBundleID: String?`、`sourceAppName: String?`、`isPinned: Bool`、`contentHash: String`（SHA-256，连续复制相同内容时只提升时间戳到队首，不重复占条数）。
     - `struct ClipboardSettings: Codable, Equatable, Sendable`（存入 `UserDefaults` 键 `"clipboard.settings.v1"`）：`enabled: Bool = false`、`maxItems: Int = 100`（范围 `10...500`）、`maxTotalBytes: Int = 128 * 1024 * 1024`、`maxSingleItemBytes: Int = 16 * 1024 * 1024`、`clearOnQuit: Bool = false`、`autoPaste: Bool = false`、`excludedBundleIDs: [String] = ["com.agilebits.onepassword7", "com.1password.1password", "com.bitwarden.desktop", "com.apple.keychainaccess"]`。
   - **本机加密存储（`ClipboardCryptoStore.swift`）**：
     - 存储根目录：`URL.applicationSupportDirectory.appending(path: "QuintBar/ClipboardHistory")`（父目录与子目录强制 `0o700`，校验 `st_uid == geteuid()` 且 `st_mode & 0o077 == 0`）。
     - 主密钥文件 `master.key`（32 字节 `SymmetricKey(size: .bits256)`，权限 `0o600`）；加密元数据索引 `index.sealed`（AAD 为 `"quintbar.clipboard.index.v1"`）；每条载荷密文 `<uuid>.payload.sealed`（AAD 为 `id.uuidString`）与图片缩略图密文 `<uuid>.thumb.sealed`。
     - 淘汰算法：插入新项后按 `isPinned == false` 的时间升序（最旧优先）移除条目并同步 `unlinkat` 对应 `.sealed` 文件，直至总条数 `<= maxItems` 且总密文载荷字节数 `<= maxTotalBytes`。
     - `func purgeAll() throws`：清空全部条目密文与索引（用于手动清空及 `clearOnQuit == true` 时的 `shutdown()` 调用）。
   - **隐私过滤与监听（`ClipboardMonitor.swift`）**：
     - 注入可测试协议 `protocol PasteboardReading`（默认适配 `NSPasteboard.general`，单测使用 `NSPasteboard.withUniqueName()`）。
     - 仅在 `enabled && !paused` 时启动 `DispatchSourceTimer`（间隔 `350 ms`，`leeway = .milliseconds(100)`），关闭或暂停时立即销毁 Timer，保证 `0%` 空闲后台开销。
     - **硬性跳过规则**（任一命中即忽略该次 `changeCount`）：
       1. 包含以下任一 `PasteboardType`：`org.nspasteboard.ConcealedType`、`org.nspasteboard.TransientType`、`org.nspasteboard.AutoGeneratedType`、`com.agilebits.onepassword`、`local.quintbar.clipboard.replay`；
       2. `IsSecureEventInputEnabled() == true`；
       3. 当前前台应用 `NSWorkspace.shared.frontmostApplication?.bundleIdentifier` 命中 `excludedBundleIDs`。
4. **避坑与约束**：
   - 严禁调用 `SecItemAdd` / `SecItemCopyMatching`；严禁在 `NSLog` / 诊断信息中打印剪贴板文本、文件路径或图片尺寸之外的内容。
   - 回写系统剪贴板时必须同时写入空数据标记类型 `NSPasteboard.PasteboardType("local.quintbar.clipboard.replay")`，防止回写内容引发死循环重复入库（除非用户置顶置前语义已由控制器显式更新时间戳）。
5. **可复制验收门禁（Verification）**：
   - 命令：`bash Clipboard/Tests/run.sh`
   - 量化标准：断言覆盖① 4 类保密/瞬态类型 100% 不落盘；② 连续相同文本去重提序；③ 超出 `maxItems` 与 `maxTotalBytes` 时仅淘汰最旧非固定项且孤儿 `.sealed` 文件数为 `0`；④ 目录 `0700` / 文件 `0600` 校验与篡改密文拒绝读取；⑤ `clearOnQuit` 触发后磁盘记录清零。全部断言 `0` 失败。

---

#### `T1.2` R03 全局呼出历史悬浮窗、可选自动粘贴与工作台设置页

1. **精确目标文件**：
   - 新建 `Clipboard/ClipboardController.swift`
   - 新建 `Clipboard/ClipboardPanel.swift`（参考 `QuickTools/QuickToolsWindow.swift` 与 `Core/DesignSystem/GlassAppearance.swift`）
   - 新建 `Clipboard/ClipboardSettingsView.swift`（复用 `Screenshots/SettingsDesign.swift` 中的 `SettingsHero`、`SettingsCard`、`SettingsRow`）
2. **现状病灶 / 缺口分析**：
   - 需要在不抢夺当前输入应用文档上下文的前提下快速检索历史，并在用户退出面板后精准把焦点还给原前台应用以完成可选自动粘贴。
3. **零歧义实施步骤**：
   - **焦点记忆与控制器（`ClipboardController.swift`）**：
     - 呼出面板前记录 `previousFrontmostApp: NSRunningApplication?`（排除 QuintBar 自身 PID）。
     - 支持搜索过滤（匹配 `previewText`、`sourceAppName`、文件名）、类型过滤（`全部` / `文本` / `图片` / `文件`）、单条固定/取消固定、单条删除、复制纯文本（富文本/文件引用转纯路径文本）与一键清空。
     - **选中回放与自动粘贴**：
       1. 将条目完整还原写入 `NSPasteboard.general`（附带 `local.quintbar.clipboard.replay` 标记；若为文件引用先逐项检查 `FileManager.default.fileExists`，全部缺失时明确报错并不覆盖当前剪贴板）；
       2. 关闭 `ClipboardPanel` 并激活 `previousFrontmostApp`；
       3. 若 `settings.autoPaste == true`：先检查 `AXIsProcessTrusted()` 与 `!IsSecureEventInputEnabled()`；两者均满足时延迟 `60 ms` 在独立队列投递虚拟键码 `kVK_ANSI_V`（`0x09`）+ `.maskCommand` 的 `CGEvent` 按下与抬起；任一不满足时不抛崩溃，仅完成剪贴板写回并更新状态提示（例如“已复制到剪贴板；开启辅助功能后可自动粘贴”）。
   - **悬浮窗与设置页 UI（`ClipboardPanel.swift`、`ClipboardSettingsView.swift`）**：
     - 悬浮窗支持 `↑`/`↓` 选行、`Enter` 确认写回（按住 `⌥ + Enter` 强制纯文本写回）、`⌘⌫` 删除当前条、`⌘P` 固定、`Esc` 关闭；适配 macOS 13–27 `SwiftUICompatibility.swift` 中的 `quintbarOnVerticalArrows` 与 Liquid Glass 降级材质。
     - 设置页首次将 `enabled` 从 `false` 切为 `true` 时，在顶部卡片明确展示本机加密、跳过密码管理器、绝不上云的隐私说明。
4. **避坑与约束**：
   - 不能使用 macOS 14+ 专属的 `.onKeyPress` 或 `ContentUnavailableView` 裸 API，必须走 `Core/Compatibility/SwiftUICompatibility.swift` 统一垫片，确保 5 档模拟 SDK（13/14/15/26/27）`-warnings-as-errors` 零警告。
5. **可复制验收门禁（Verification）**：
   - 命令：`bash Clipboard/Tests/run.sh`（扩展控制器回放、缺失文件保护、未授权辅助功能自动降级及离屏 `NSHostingView` 布局挂载检查）。
   - 量化标准：控制器状态机与 UI 离屏渲染 `0` 失败、`0` 编译警告。

---

#### `T1.3` R03 宿主壳层、全局热键/手势命令与便携配置隔离接入

1. **精确目标文件**：
   - 修改 `Scripts/sources.sh`（第 `35–54` 行 `quintbar_collect_all_sources` 新增 `quintbar_collect_dir_sources "Clipboard" 0`）
   - 修改 `test.sh`（第 `70–83` 行新增 `bash Clipboard/Tests/run.sh`）
   - 修改 `Gestures/GestureBindings.swift`（第 `174–230` 行 `QuintBarCommandKind` 新增 `case clipboardHistory`，`QuintBarCommand` 新增 `static let clipboardHistory`、更新 `isValid` 与 `label = "打开剪贴板历史"`）
   - 修改 `App/Shell/ToolCommandDispatcher.swift`（第 `48–93` 行支持 `.clipboardHistory` 分发）
   - 修改 `App/Shell/ToolModel.swift`（第 `8–52` 行 `ToolPage` 新增 `case clipboard` 标题 `"剪贴板历史"` 图标 `"doc.on.clipboard"`；挂载 `let clipboard = ClipboardController()`；`shutdown()` 接入 `clipboard.shutdown()` 执行退出清理）
   - 修改 `App/Shell/ControlCenter.swift`（第 `4–43` 行 `summary` 与 `"输入"` 侧栏分组加入 `.clipboard`，内容路由加入 `case .clipboard: ClipboardSettingsView(controller: model.clipboard)`）
   - 修改 `App/Shell/AppDelegate+Menus.swift`（菜单栏快捷菜单增加「剪贴板历史」打开面板、暂停/恢复记录与清空入口）
   - 修改 `App/Configuration/PortableConfiguration.swift` & `ConfigurationAdapters.swift`（仅可选同步快捷键绑定，**添加单测断言确保剪贴板历史内容与密钥绝不出现在导出 JSON 中**）
2. **现状病灶 / 缺口分析**：
   - 新增 `QuintBarCommandKind` 枚举值后，手势绑定、全局命令热键与便携配置命令校验会共同消费该枚举，必须同步对齐所有 `switch` 分支。
3. **零歧义实施步骤**：
   - 在 `ToolModel` 初始化时绑定 `dispatcher.onQuickTool`（或专属回调）响应 `.clipboardHistory` → 调用 `clipboard.togglePanel()`。
   - 在 `AppDelegate.applicationWillTerminate` -> `model.shutdown()` 链路确保当 `clipboard.settings.clearOnQuit == true` 时同步完成 `purgeAll()`。
4. **避坑与约束**：
   - `PortableConfiguration` 的 schema 向后兼容：新增热键枚举解码旧版配置文件不得报错，导出文件体积与字段不得泄露任何 `ClipboardHistory` 目录数据。
5. **可复制验收门禁（Verification）**：
   - 命令：`./test.sh`
   - 量化标准：5 档模拟 SDK（13/14/15/26/27）+ `--without-gestures --without-fans --without-finder` 裁剪编译 `-warnings-as-errors` 全部 `0` 错误 `0` 警告，`Clipboard/Tests/run.sh` 及既有全量测试套件 100% PASS。

---

### 阶段二：R07 本地图片压缩与格式转换（`ImageTools/`）

#### `T2.1` R07 ImageIO 离线编解码、动态格式矩阵、EXIF/GPS 脱敏与副本输出核心

1. **精确目标文件**：
   - 新建 `ImageTools/ImageToolTypes.swift`
   - 新建 `ImageTools/ImageProcessor.swift`
   - 新建 `ImageTools/ImageOutputNaming.swift`
   - 新建 `ImageTools/Tests/main.swift`、`ImageTools/Tests/run.sh`
2. **现状病灶 / 缺口分析**：
   - `Screenshots/CaptureMarkup.swift`（第 `584–588` 行）仅针对截图内存 `CGImage` 做固定 PNG/JPG 编码，缺少面向外部任意图像文件的格式能力探测、EXIF 方向烘焙/保留、GPS 隐私剥离、透明通道底色合成、动图静帧保护及防覆盖副本命名。
3. **零歧义实施步骤**：
   - **动态格式矩阵（`ImageToolTypes.swift`）**：
     - 候选格式枚举：`enum ImageOutputFormat: String, CaseIterable, Codable, Identifiable, Sendable { case keepOriginal, jpeg, png, heic, webp, tiff }`。
     - 运行时可用性查询：`static func supportedOutputFormats() -> [ImageOutputFormat]` 通过 `Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])` 过滤（例如在不支持 WebP **编码**的系统版本上自动隐藏 `.webp` 输出项，仅保留系统实际可写格式，杜绝运行时编码失败假开关）。
     - 处理参数 `struct ImageJobOptions: Codable, Equatable, Sendable`：
       - `outputFormat: ImageOutputFormat = .keepOriginal`
       - `quality: Double = 0.82`（范围 `0.10...1.00`，对有损/支持质量参数的格式生效）
       - `maxLongEdge: Int? = nil`（如 `1280`、`1920`、`2560`、`3840` 或自定义像素；只缩小不放大）
       - `stripGPS: Bool = true`（**用户确认默认开启**）
       - `stripAllMetadata: Bool = false`
       - `matteColorRGB: (Double, Double, Double) = (1.0, 1.0, 1.0)`（透明图转 JPEG 等无 Alpha 格式时的合成背景色，默认纯白）
       - `outputDestination: ImageOutputDestination = .sameDirectoryCopy`（同目录副本或指定输出目录）
   - **离线图像处理流水线（`ImageProcessor.swift`）**：
     - 输入校验：使用 `lstat` 确认目标为普通文件（`(st_mode & S_IFMT) == S_IFREG`），拒绝符号链接、目录或 `> 200 MiB` 异常超大单文件。
     - 动图保护：`CGImageSourceGetCount(source) > 1` 且目标格式不支持多帧或执行缩放重编码时，返回显式警告/策略（默认拒绝把 GIF/APNG 静默压成单帧静图，除非用户在选项中显式开启“动图仅提取首帧”）。
     - 缩放与方向：使用 `CGImageSourceCreateThumbnailAtIndex`（设置 `kCGImageSourceCreateThumbnailFromImageAlways: true`、`kCGImageSourceCreateThumbnailWithTransform: true`、`kCGImageSourceShouldCacheImmediately: true`）按 `maxLongEdge` 或原始长边生成方向已校正的 `CGImage`，重置输出属性中的 `kCGImagePropertyOrientation = 1` 防止二次旋转。
     - 元数据净化：读取原图 `CGImageSourceCopyPropertiesAtIndex`；当 `stripAllMetadata == true` 时仅保留色彩配置与像素宽高；当 `stripGPS == true` 时显式移除 `kCGImagePropertyGPSDictionary`；写入 `kCGImageDestinationLossyCompressionQuality` 与透明转不透明时的 `kCGImageDestinationBackgroundColor`。
     - **副本输出与反向变大保护（`ImageOutputNaming.swift`）**：
       - 默认生成不冲突文件名（例如 `IMG_001-qb.jpg`，若已存在递增为 `IMG_001-qb-2.jpg`，采用 `O_CREAT | O_EXCL` 抢占防并发撞名）；
       - 若输出格式与原格式相同且处理后字节数 `>= originalBytes`：在单张结果中标记 `sizeIncreasedWarning = true`（如“压缩后体积未减小（+4.2%），已按原设置保留副本/提示无需替换”），绝不修改原文件一字节。
4. **避坑与约束**：
   - 批量处理必须套在 `autoreleasepool` 与有界并发（`maxConcurrent = 3`）中执行，避免一次拖入 100 张 48MP 照片撑爆内存（参考 `v0.2.37` 内存纪律）。
5. **可复制验收门禁（Verification）**：
   - 命令：`bash ImageTools/Tests/run.sh`
   - 量化标准：程序化合成① 带 `{GPS}` 经纬度字典与 Orientation=6 的测试 JPEG → 验证输出方向正确、`{GPS}` 字典彻底为 `nil`、原图 SHA-256 完全不变；② 带 Alpha 通道 PNG 转 JPEG → 验证底色正确合成无黑底；③ 多帧 GIF 默认受保护不被静默毁帧；④ 同名文件并发输出自动编号零覆盖。

---

#### `T2.2` R07 批量拖拽对比预览工作台视图与体积预估防抖控制器

1. **精确目标文件**：
   - 新建 `ImageTools/ImageToolsController.swift`
   - 新建 `ImageTools/ImageToolsView.swift`
2. **现状病灶 / 缺口分析**：
   - 用户批量压缩或转格式前需要直观看到预计输出大小、节省百分比与画质变化，且在任务进行中能随时取消、查看单张失败原因。
3. **零歧义实施步骤**：
   - `ImageToolsController`（`@MainActor final class`）：
     - 维护队列 `items: [ImageBatchItem]`、当前选中预览项 `selectedItemID`、运行状态 `isRunning`、进度 `completedCount / totalCount`。
     - **200ms 防抖预估**：当用户拖动 `quality` 滑杆、切换 `outputFormat` 或修改 `maxLongEdge` 时，取消上一次预估 `Task`，延迟 `200 ms` 在后台对当前选中预览图执行内存 `CFMutableData` 试编码，即时更新“原大小 → 预计大小（节省 X%）”与预览图。
     - 支持外部直接注入文件列表 `enqueue(urls: [URL])`（若拖入文件夹，自动展开一层普通图片文件），供 Finder 右键与快捷工具直接调用。
     - 提供「开始批量处理」「取消当前批次」「清空已完成」「在 Finder 中显示输出文件」操作。
   - `ImageToolsView`：
     - 上方/左侧为图片拖拽队列（显示缩略图、原始尺寸/大小、处理后大小与节省率徽标、逐项状态/错误原因）；
     - 右侧为参数卡片（目标格式选择器仅展示 `supportedOutputFormats()`、质量滑杆、最长边限制、默认勾选的「移除 GPS 位置信息」开关、输出目录选择）及原图/预览切换视图。
4. **避坑与约束**：
   - 取消批次时，已完成项保留有效副本，正在编码的临时文件必须清理干净，不留 0 字节残缺半成品。
5. **可复制验收门禁（Verification）**：
   - 命令：`bash ImageTools/Tests/run.sh`（包含防抖取消、批量部分失败隔离及离屏视图挂载测试）。
   - 量化标准：混入 1 个损坏图片 + 3 个正常图片批量执行时，3 个正常项成功产出、1 个损坏项准确记录中文失败原因且整批不中断；取消操作无残余 `.tmp` 文件。

---

#### `T2.3` R07 Finder 右键菜单、快捷工具（⇧⌘K）与工作台三入口联动

1. **精确目标文件**：
   - 修改 `Finder/Shared/FinderCommand.swift`（第 `21–107` 行 `FinderCommand` 新增 `case imageTools`，`semanticSymbol = "photo.badge.arrow.down"`，`title = "压缩与转换图片…"`）
   - 修改 `Finder/Extension/FinderSync.swift`（第 `110–145` 行 & `185–250` 行接入 `.imageTools` 右键/工具栏菜单动作，天然继承 `FinderMenuPreferences` 的一级菜单/QuintBar 子菜单自定义能力）
   - 修改 `Finder/Host/FinderIntegration.swift`（第 `14–16` 行新增 `var onOpenImageTools: (([URL]) -> Void)?`，第 `56–115` 行 `perform` 增加 `case .imageTools:` 回调）
   - 修改 `QuickTools/`（在快捷工具目录/搜索中支持「图片压缩与格式转换」内置入口，以及在搜出图片文件时的快捷操作动作）
   - 修改 `App/Shell/ToolModel.swift` & `App/Shell/ControlCenter.swift`（`ToolPage` 新增 `case imageTools` 标题 `"图片处理"` 图标 `"photo.on.rectangle.angled"`，归入侧栏 `"捕获与识别"` 分组；在 `ToolModel` 绑定 `FinderIntegration.shared.onOpenImageTools` → 自动切到 `.imageTools` 页、前置工作台并调用 `imageTools.enqueue(urls:)`）
   - 修改 `Scripts/sources.sh` 与 `test.sh`（加入 `ImageTools` 源收集与 `bash ImageTools/Tests/run.sh`，并更新 `Finder/Tests/` 枚举覆盖断言）
2. **现状病灶 / 缺口分析**：
   - `test.sh` 第 `49–63` 行独立编译 `Finder/Shared/*.swift` 和 `Finder/Extension/FinderSync.swift`（不链接主应用模块），且第 `28` 行会测试 `--without-finder` 编译裁剪。若在 `Finder/*` 中引用 `ImageTools` 类型会直接破坏独立扩展构建！
3. **零歧义实施步骤**：
   - 严格沿用 `stageForShelf` 的解耦架构：`Finder` 扩展仅负责通过 `FinderBridge` 发送 `FinderRequest(command: .imageTools, urls: targets)`；主进程 `FinderIntegration` 验签通过后触发闭包 `onOpenImageTools?(urls)`；当 `--without-finder` 启用时，`ImageTools` 工作台面板与快捷工具入口依然 100% 独立可用。
4. **避坑与约束**：
   - 新增 `FinderCommand.imageTools` 后，需检查 `FinderMenuPreferences` 的旧版配置升级映射，确保老用户原有的菜单顺序与隐藏项不被重置。
5. **可复制验收门禁（Verification）**：
   - 命令：`./test.sh`
   - 量化标准：`build/check-finder`、`build/check-finder-menu`、`Finder/Tests/bridge-smoke.sh`、`build/check-finder-destinations`、`ImageTools/Tests/run.sh` 与 5 档模拟 SDK + 裁剪矩阵全部 PASS。

---

### 阶段三：R06 本机应用卸载与残留管理（`AppUninstaller/`）

#### `T3.1` R06 本机应用扫描去重、体积/最近使用时间采集与系统保护分级

1. **精确目标文件**：
   - 新建 `AppUninstaller/AppUninstallTypes.swift`
   - 新建 `AppUninstaller/AppInventoryScanner.swift`
2. **现状病灶 / 缺口分析**：
   - `Shortcuts/AppShortcutScan.swift`（第 `20–99` 行）已有标准应用目录枚举与 `Info.plist` 校验，但它是为快捷键扫描设计的（会按 `bundleID` 直接丢弃同 ID 多副本并包含 `Finder.app`），而应用卸载必须：① 准确识别系统受保护应用并标为不可卸载；② 异步统计每个 `.app` 包的磁盘占用字节；③ 读取系统最近使用时间而不伪造数据。
3. **零歧义实施步骤**：
   - 扫描范围：`/Applications`、`~/Applications`、`/System/Applications`（最多深入 3 层非包目录，跳过符号链接与 `.Trash`），按 `standardizedFileURL.path` 去重。
   - **保护分级（`enum AppProtectionReason: Equatable, Sendable`）**：
     - `.systemProtected`：路径位于 `/System/`、`/Library/Apple/`，或 `bundleID == "com.apple.finder"`，或 `stat` 含 `SF_RESTRICTED`（SIP 受限标志 `0x00080000`）；
     - `.selfApplication`：路径等于 `Bundle.main.bundleURL.standardizedFileURL` 或 `bundleID == Bundle.main.bundleIdentifier`（禁止卸载正在运行的 QuintBar 自身）；
     - `.permissionReadOnly`：父目录对当前 `geteuid()` 不可写且不属于标准用户可移入废纸篓范围（提示需在 Finder 中手动以管理员身份处理，不静默提权）。
   - **体积与最近使用时间采集**：
     - 异步后台 `Task` 分批计算包体积（遍历包内 `totalFileAllocatedSizeKey ?? fileSizeKey`，每 200 个文件检查 `Task.isCancelled`，界面明确标注“磁盘分配大小”）；
     - 使用 `MDItemCreateWithURL(nil, appURL as CFURL)` 读取 `kMDItemLastUsedDate as? Date`；若 Spotlight 未索引或返回 `nil`，模型记为 `lastUsedAt = nil`（UI 显示 `"暂无记录"` + 来源标签 `"Spotlight 元数据"`）。
4. **避坑与约束**：
   - 扫描过程必须支持随时取消（离开页面或重新刷新时立即终止旧 `Task`），图标按需在主线程通过 `NSWorkspace.shared.icon(forFile:)` 获取并控制缓存尺寸。
5. **可复制验收门禁（Verification）**：
   - 命令：`bash AppUninstaller/Tests/run.sh`（在临时沙箱目录构造模拟第三方 `.app`、系统路径 `.app`、损坏包与 QuintBar 自身路径，验证去重、体积统计、取消响应与保护分级 100% 准确）。

---

#### `T3.2` R06 精确 Bundle ID 关联残留发现引擎与防误删路径护栏

1. **精确目标文件**：
   - 新建 `AppUninstaller/AppResidualScanner.swift`
2. **现状病灶 / 缺口分析**：
   - 第三方卸载工具最严重的事故是按短应用名（如 `"Code"`、`"Mail"`、`"Google"`）模糊匹配误删用户代码仓或同厂商其他软件的共享数据。
3. **零歧义实施步骤**：
   - **严格限定 9 类 `~/Library` 白名单父目录**：
     1. `~/Library/Application Support`（类别：应用支持数据）
     2. `~/Library/Caches`（类别：缓存）
     3. `~/Library/Preferences`（类别：偏好设置，匹配 `<bundleID>.plist` 及 `ByHost/<bundleID>.*.plist`）
     4. `~/Library/Containers`（类别：沙箱容器，匹配 `<bundleID>`）
     5. `~/Library/Group Containers`（类别：共享容器，仅当目录名以 `.<bundleID>` 结尾或精确包含完整 `<bundleID>` 时归为精确项）
     6. `~/Library/Saved Application State`（类别：窗口恢复状态，匹配 `<bundleID>.savedState`）
     7. `~/Library/HTTPStorages`（类别：网络存储，匹配 `<bundleID>` 或 `<bundleID>.binarycookies`）
     8. `~/Library/WebKit`（类别：内嵌网页缓存，匹配 `<bundleID>`）
     9. `~/Library/Logs`（类别：日志，精确匹配 `<bundleID>`）
   - **双层置信度与默认不勾选铁律**：
     - `.exactBundleID`：目录/文件名与完整 `CFBundleIdentifier`（大小写不敏感，且 `bundleID` 至少含 2 个点分段、长度 `>= 6`）精确匹配；**初始 `isSelected = false`**（符合用户拍板 A4“默认不勾选”）；
     - `.needsManualReview`：仅在 `Application Support` / `Logs` / `Caches` 下与 `CFBundleName` 完整同名（排除长度 `< 4` 或命中通用词/大厂共享根词库 `["Apple", "Google", "Microsoft", "Adobe", "JetBrains", "Mozilla", "Common", "Default", "User", "QuintBar"]`）；UI 单独折叠显示为“待确认（可能与其他应用共享）”，禁止被“勾选全部精确关联项”快捷按钮选中。
   - **绝对禁区硬校验（`AppResidualPathGuard.isSafeCandidate`）**：
     - 候选路径 `lstat` 不得是指向 `~/Library` 外部的符号链接；
     - 候选路径标准化后必须严格以 `~/Library/<上述9类子目录>/` 为前缀，且深度至少多 1 级（绝不能等于 `~/Library/Caches` 本身）；
     - 严禁返回 `~/Documents`、`~/Desktop`、`~/Downloads`、`~/Movies`、`~/Music`、`~/Pictures` 或 `/System`、`/Library` 下的任何路径。
4. **避坑与约束**：
   - 若用户未授予 QuintBar 完全磁盘访问权限导致 `~/Library/Containers` 等部分受 TCC 保护目录返回 `EPERM`，捕获错误并在界面提示“部分沙箱容器受系统隐私保护未读取”，不得崩溃或静默假称“0 残留”。
5. **可复制验收门禁（Verification）**：
   - 命令：`bash AppUninstaller/Tests/run.sh`
   - 量化标准：构造含精确 Bundle ID 残留、共享厂商目录（如 `Google`）、指向 `~/Documents` 的恶意符号链接、短名称应用（如 `Git`）等测试用例，验证① 所有返回项初始 `isSelected == false`；② 恶意符号链接与厂商共享根 100% 被拦截；③ `~/Documents` 零触碰。

---

#### `T3.3` R06 运行态检测、身份二次核验与废纸篓可恢复卸载执行器

1. **精确目标文件**：
   - 新建 `AppUninstaller/AppUninstallExecutor.swift`
   - 新建 `AppUninstaller/Tests/main.swift`、`AppUninstaller/Tests/run.sh`
2. **现状病灶 / 缺口分析**：
   - 扫描完成到用户点击“移入废纸篓”之间存在时间窗口（TOCTOU），应用可能刚被启动、或原路径被替换为符号链接/其他版本应用；同时直接物理删除无法后悔。
3. **零歧义实施步骤**：
   - **卸载前运行态拦截**：
     - 查询 `NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == target.bundleID || $0.bundleURL?.standardizedFileURL == target.url }`；
     - 若存在运行实例：返回 `.runningInstancesFound([pid_t])`，由 UI 弹窗让用户选择「请求应用正常退出并继续」或「取消」；调用 `app.terminate()` 后最多等待 `3.0s`，仍未退出则中止本次卸载并明确告知“应用未响应退出，请先保存工作并手动退出后再卸载”（绝不默认 `forceTerminate()` 导致用户未保存文档丢失）。
   - **TOCTOU 身份二次核验**：
     - 对 `.app` 本体：再次执行 `lstat` 确认非符号链接、读取 `Contents/Info.plist` 确认 `CFBundleIdentifier == target.bundleID` 且 `dev_t`/`ino_t` 与扫描快照一致；重新跑一遍 `AppProtectionReason` 校验。
     - 对用户显式勾选的每一条残留路径：重新执行 `AppResidualPathGuard.isSafeCandidate` 与 `dev_t`/`ino_t` 复核。
   - **废纸篓移入执行（可恢复）**：
     - 通过注入协议 `TrashRecycling`（生产实现调用 `FileManager.default.trashItem(at:resultingItemURL:)`，在系统废纸篓建立原路径映射，支持 Finder 右键「放回原处」恢复）；
     - 批量或连带残留移入时逐项记录结果（成功移入废纸篓的路径、原路径、大小、失败项原因），汇总展示真实结果，**绝不承诺废纸篓清空前磁盘可用空间立即增加**（兼容 APFS 快照解释）。
4. **避坑与约束**：
   - 全仓库 `AppUninstaller/` 生产代码中**严禁出现 `FileManager.default.removeItem`**（单元测试将用源码静态扫描或 Mock 强校验只走 `trashItem`）！
   - 遇到权限不足（`EACCES` / `EPERM`）时如实报告失败项并提供「在 Finder 中定位」按钮，不弹 `osascript ... with administrator privileges` 提权框。
5. **可复制验收门禁（Verification）**：
   - 命令：`bash AppUninstaller/Tests/run.sh`
   - 量化标准：① 模拟 TOCTOU 替换 `.app` 的 `Info.plist` 或 `inode` → 100% 拒绝移入废纸篓；② 模拟运行中进程未退出 → 100% 中止卸载；③ 正常卸载后原 `.app` 与已勾选残留均出现在隔离测试 Trash 目录，未勾选项 100% 原封不动。

---

#### `T3.4` R06 工作台卸载管理界面、多维排序筛选与文档/回归总验收

1. **精确目标文件**：
   - 新建 `AppUninstaller/AppUninstallerController.swift`
   - 新建 `AppUninstaller/AppUninstallerView.swift`
   - 修改 `App/Shell/ToolModel.swift` & `App/Shell/ControlCenter.swift`（`ToolPage` 新增 `case appUninstaller` 标题 `"应用卸载"` 图标 `"trash.square"`，归入侧栏 `"文件与设备"` 分组）
   - 修改 `QuickTools/`（快捷工具内置入口支持快速跳转到「应用卸载」）
   - 修改 `Scripts/sources.sh` 与 `test.sh`（加入 `AppUninstaller` 源收集与 `bash AppUninstaller/Tests/run.sh`）
   - 同步文档：`docs/ARCHITECTURE.md`、`docs/todo/README.md`（更新 `R03`、`R06`、`R07`、`R10` 状态）、`docs/designs/SITEMAP.md`
2. **现状病灶 / 缺口分析**：
   - 需要将三项新增能力完整接入工作台主导航与全局回归脚本，并把 `docs/todo/README.md` 中滞后的需求状态（含已完成但未回写的 `R10`）一并校准。
3. **零歧义实施步骤**：
   - `AppUninstallerView` 双栏/主从布局：
     - 顶部工具栏：搜索框、排序选择器（按占用体积降序、最近使用最久远优先、名称排序）、过滤开关（隐藏系统受保护应用 / 全部显示）、扫描进度与「取消/重新扫描」按钮；
     - 应用列表：显示图标、名称、版本、安装路径缩写、体积、最近使用时间（或“暂无记录”）、受保护徽标；支持多选卸载（批量确认弹窗必须逐一列出所有目标 `.app` 名称与路径）；
     - 详情抽屉/侧板：展示当前应用的精确关联数据清单（每项含类别、相对路径、大小、Finder 定位按钮，复选框默认全部未选中）以及折叠的“待人工核对项”，底部提供「移入废纸篓…」主按钮。
4. **避坑与约束**：
   - 遵守项目级 `AGENTS.md` 版本号管理规则：日常代码提交不擅自篡改大/次版本号（`Major.Minor`）；若在总验收后执行升级构建/发布新版本，仅自动递增 `VERSION` 的小版本号（Patch `0.2.58` → `0.2.59`）。
5. **可复制验收门禁（Verification）**：
   - 命令：`./test.sh`
   - 量化标准：
     - Rust 核心检查（若启用）PASS；
     - macOS `13 / 14 / 15 / 26 / 27` 五档模拟 SDK `-warnings-as-errors` 类型检查 100% PASS；
     - `--without-gestures --without-fans --without-finder` 全裁剪编译 100% PASS；
     - `Clipboard/Tests/run.sh`、`ImageTools/Tests/run.sh`、`AppUninstaller/Tests/run.sh` 及既有全部模块测试套件 `0` 失败。

---

## 5. 执行过程设计微调与无缝交接日志

| 时间（UTC+8） | 阶段 / 任务 | 动作与结论 | 关联提交 / 证据 | 下一待办指针 |
| --- | --- | --- | --- | --- |
| `2026-12-27 00:50` | 计划立项基线 | 基于 `v0.2.58 (bef87eb)` 只读代码核对与用户拍板的 4 项产品边界（A1–A4），建立 `R03 → R07 → R06` 共 3 阶段 10 项原子任务的开发计划、JSON 台账与离线 HTML 看板。 | `docs/plan/r03-r07-r06-efficiency-tools-plan.*` | 等待用户确认计划后，从 **`T1.1`**（R03 本机加密存储与隐私过滤引擎）开始执行 |
| `2026-12-27 01:00` | `T1.1` | 完成 ClipboardTypes / ClipboardCryptoStore / ClipboardMonitor 与自动化测试套件。 | PASS: bash Clipboard/Tests/run.sh（38+ 项加密/0700权限/保密跳过/防环/FIFO淘汰断言 0 失败） | `T1.2` |
| `2026-12-27 01:03` | `T1.2` | 完成 ClipboardController、ClipboardPanel 非抢焦悬浮窗与 ClipboardSettingsView 工作台设置页。 | PASS: bash Clipboard/Tests/run.sh（55+ 项存储/回放/无障碍降级/退出清空与离屏 UI 断言 0 失败） | `T1.3` |
| `2026-12-27 01:12` | `T1.3` | 完成 R03 宿主壳层、全局热键/手势命令、状态栏菜单及便携导出零泄露接入，阶段一 P1 全部闭环。 | PASS: 5 档模拟 SDK (13–27) + 全裁剪 -warnings-as-errors + Clipboard/Shortcuts/ConfigMigration/GestureBindings 全绿 | `T2.1` |
| `2026-12-27 01:12` | `T2.1` | 完成 ImageTools 核心离线编解码、GPS 默认脱敏与 O_EXCL 无冲突副本输出引擎。 | PASS: bash ImageTools/Tests/run.sh（动态格式探测/GPS剥离/EXIF方向校正/透明底色合成/动图保护/lstat防符号链接 0 失败） | `T2.2` |
| `2026-12-27 01:13` | `T2.2` | 完成 ImageToolsController 防抖体积预估、有界并发批处理与 ImageToolsView 对比预览视图。 | PASS: bash ImageTools/Tests/run.sh（26+ 项编解码/GPS脱敏/防抖预估/有界并发错误隔离与离屏 UI 断言 0 失败） | `T2.3` |
| `2026-12-27 01:14` | `T3.1` | 完成 AppUninstallTypes 与 AppInventoryScanner 本机应用保护分级扫描引擎。 | PASS: bash AppUninstaller/Tests/run.sh（应用扫描去重、体积统计、Spotlight日期读取与系统/SIP/自身保护分级通过） | `T3.2` |
| `2026-12-27 01:14` | `T3.2` | 完成 AppResidualScanner 精确 Bundle ID 残留发现与路径防误删护栏。 | PASS: bash AppUninstaller/Tests/run.sh（9 类 ~/Library 白名单、默认不勾选、符号链接指向 ~/Documents 拦截、Google 共享根拦截通过） | `T3.3` |
| `2026-12-27 01:14` | `T3.3` | 完成 AppUninstallExecutor 可恢复废纸篓执行器与 TOCTOU 防护单测。 | PASS: bash AppUninstaller/Tests/run.sh（运行态拦截、TOCTOU 身份复核、零 removeItem 强制进废纸篓 25 项断言 0 失败） | `T2.3` |
| `2026-12-27 01:30` | `T2.3` | 完成 R07 图片压缩与格式转换 Finder 右键、快捷工具与工作台三入口联动，阶段二 P2 闭环。 | PASS: Finder 4 套扩展测试 + QuickTools 内置工具与图片二级菜单 + --without-finder 裁剪编译全绿 | `T3.4` |
| `2026-12-27 01:30` | `T3.4` | 完成 R06 工作台界面、独立上下文安全审校 8 项加固（防索引覆写/防撕裂读/防焦点串台/防同前缀兄弟应用误匹配/IPTC位置剥离/退出门禁保护）、文档同步与 v0.2.59 生产构建，全计划 10/10 闭环。 | PASS: 全部 27 套回归门禁 + 独立安全审校 8 项加固回归（Clipboard 63项 / ImageTools 27项 / AppUninstaller 37项 0 失败）+ ./build.sh v0.2.59 生产签名打包通过 | `DONE` |
