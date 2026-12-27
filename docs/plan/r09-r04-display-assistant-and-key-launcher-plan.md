# QuintBar 显示器屏幕助手融合升级（R09）与双模键位直达（R04）分阶段开发计划

> **计划编号**：`r09-r04-display-assistant-and-key-launcher-plan`<br>
> **基线版本**：`v0.2.68`（`main @ 37b1c47`） · **最低系统兼容**：macOS 13.0 – macOS 27<br>
> **需求依据**：[待完善功能备忘录（R04 / R09）](../todo/README.md) · [系统架构](../ARCHITECTURE.md) · [键盘管理设计](../designs/001-keyboard-management.md)<br>
> **配套台账**：[JSON 状态台账](r09-r04-display-assistant-and-key-launcher-plan-task-status.json) · [可视化 HTML 看板](r09-r04-display-assistant-and-key-launcher-plan.html)

<!-- TASK_STATUS_START -->
## 1. 工作项进度总表（全景台账）

| 工作项 | 优先级 | 状态 | 预计总耗时（AI 工时） | 实际耗时 | 已完成/总任务 | 完成进度 | 验收依据或备注 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| **总计（全计划汇总）** | **P0** | **已完成** | **4.25 h** | **0.86 h** | **8/8** | **100.0%** | 仅统计 8 个末级叶子任务；每阶段执行模块单测与 5 档 SDK 编译门禁 |
| **P1 阶段一：R09 原位升级「显示器」模块整合屏幕助手（零冗余合并）** | **P0** | **已完成** | **1.65 h** | **0.11 h** | **3/3** | **100.0%** | 硬件指纹记忆 + 三层异步调光（DisplayServices / 后台 IOAVService DDC / Gamma 软件调暗）+ 系统夜览 + 全屏 HiDPI/刷新率 15s 回滚 + 无损保留清晰放大覆盖 |
| ↳ `T1.1` R09 显示器硬件指纹模型、三层异步亮度/暖色引擎与系统夜览桥接 | P0 | 已完成 | 0.55 h | 0.04 h | 1/1 | 100.0% | PASS: bash Display/Tests/run.sh（硬件指纹稳定性、DisplayServices/后台IOAVService DDC/Gamma三层调光路由、0.22防黑屏下限与DDC校验和通过） |
| ↳ `T1.2` R09 全显示器 HiDPI/1x 分辨率与刷新率目录及 15 秒超时自动回滚事务控制器 | P0 | 已完成 | 0.55 h | 0.04 h | 1/1 | 100.0% | PASS: bash Display/Tests/run.sh（全显示器HiDPI/1x分辨率与降序刷新率聚合、15s倒计时超时自动回滚与光标所在屏幕步进调光通过） |
| ↳ `T1.3` R09 统一「显示器」工作台操控界面（多屏切换卡 + 调光护眼 + 模式回滚条 + 按需系统覆盖）与单测 | P0 | 已完成 | 0.55 h | 0.03 h | 1/1 | 100.0% | PASS: bash Display/Tests/run.sh（统一显示器工作台界面、状态栏快捷调光条组件与全量单测 0 告警通过） |
| **P2 阶段二：R04 双模键位直达引擎与可视化物理键帽浮窗** | **P0** | **已完成** | **1.65 h** | **0.08 h** | **3/3** | **100.0%** | ANSI 物理键码拓扑 + 应用/内置动作绑定与缺失修复 + 呼出浮窗单键触发 + 可选修饰键后台直达与冲突检测 |
| ↳ `T2.1` R04 物理 ANSI 键位拓扑建模、应用/内置动作稳定绑定存储与跨模块热键冲突检测器 | P0 | 已完成 | 0.50 h | 0.03 h | 1/1 | 100.0% | PASS: bash KeyLauncher/Tests/run.sh（5行59键物理ANSI拓扑、JSON持久化归一化、缺失应用降级与热键冲突检测通过） |
| ↳ `T2.2` R04 双模触发控制器（全局呼出键帽浮窗单键拦截 + 可选修饰键组合直达 + 安全输入自动暂停） | P0 | 已完成 | 0.60 h | 0.03 h | 1/1 | 100.0% | PASS: bash KeyLauncher/Tests/run.sh（无边框浮窗单键防漏字/防连发、Carbon KYLN 差分注册注销与 Secure Input 静默保护通过） |
| ↳ `T2.3` R04 可视化物理键帽面板视图（工作台点击绑定弹窗 & 居中悬浮启动面板）与模块单测 | P0 | 已完成 | 0.55 h | 0.02 h | 1/1 | 100.0% | PASS: bash KeyLauncher/Tests/run.sh（工作台编辑模式与悬浮启动模式双视图离屏挂载及全量断言 0 告警通过） |
| **P3 阶段三：工作台/状态栏快捷调光打通、独立审校与真机双屏验收** | **P0** | **已完成** | **0.95 h** | **0.67 h** | **2/2** | **100.0%** | 状态栏扩展面板/右键菜单快捷调光接入（零新增常驻图标）+ 快捷键查询/手势打通 + 5-SDK 门禁 + v0.2.69 真机验收 |
| ↳ `T3.1` 工作台导航、状态栏扩展栏/菜单快捷调光护眼入口、快捷工具与热键冲突查询全链路接入 | P0 | 已完成 | 0.50 h | 0.30 h | 1/1 | 100.0% | 接入 Scripts/sources.sh、ToolModel、ControlCenter、AppDelegate+Menus、DisplayMenuBarQuickStrip、QuickTools、Shortcuts 与 UpdateReadiness，通过 5-SDK (13/14/15/26/27) + 裁剪矩阵 -warnings-as-errors 检查 |
| ↳ `T3.2` 独立安全/并发审校、5 档 SDK + 裁剪编译门禁、v0.2.69 签名实装与双屏真机 E2E 验收 | P0 | 已完成 | 0.45 h | 0.37 h | 1/1 | 100.0% | 完成独立 Subagent 安全/并发审计并修复全部 7 项风险（DisplayDDCActor 单消费者最新值合并节流、CBBlueLightClient NSGetSizeAndAlignment 边界校验、升级硬件背光自动清残留 Gamma、分辨率试用期 .forAppOnly 会话保护、KeyLauncher 录制转发与差分热键注册）；通过 5-SDK (13/14/15/26/27) + 裁剪矩阵及全量单测；升级 v0.2.69 安装至 ~/Applications/QuintBar.app 并通过双屏（Mi Monitor 4K + 内建视网膜屏）真机 Retina 实测验收 |
<!-- TASK_STATUS_END -->

---

## 2. 已拍板产品与技术决策基线（2026-12-27）

| 决策编号 | 决策主题 | 用户确认结论 | 工程与安全约束 |
| --- | --- | --- | --- |
| **D1** | `R09` 与既有「显示器」关系 | **零冗余原位合并**：直接升级现有 `Display/`（工作台「窗口与桌面 → 显示器」），不新建重复页面 | 100% 保留既有 `MSI MD342CQP` `2580×1080` 2× HiDPI 系统覆盖安装/备份/还原能力与全部安全单测，作为该页底部的按需高级卡片 |
| **D2** | 多屏硬件亮度与降级诚实性 | 三层自动适配：`DisplayServices` 原生背光（内建屏/Apple 屏）→ 后台异步 Actor `IOAVService` DDC/CI（支持 DDC 的外接屏）→ `CGDisplayTransfer` Gamma 软件调暗（不支持 DDC 时诚实标注「软件调暗」） | 实测 `Mi Monitor (0x61a9:0x27a1)` 当前链路的 `IOAVServiceReadI2C` 单次超时约 `6s`（`0xe0114103`），严禁在 `@MainActor` 同步调用 DDC；首次后台探测后缓存能力并在退出/停用时自动还原 `CGDisplayRestoreColorSyncSettings()` |
| **D3** | `R09` 快捷调光入口形态 | 除工作台「显示器」页外，复用现有 QuintBar 状态栏扩展面板与右键菜单集成快捷调光与夜览入口 | **不新增第二个常驻状态栏图标**；同步提供全局热键/手势动作「调亮/调暗当前鼠标所在屏幕」与「切换夜览」 |
| **D4** | `R04` 键位直达触发与绑定范围 | **双模式支持**：默认「按呼出键弹出键帽浮窗 → 按单键启动」，同时支持可选开启「修饰键（`⌥` / `⌃` / `⌃⌥` / `⌃⌘`）+ 键位」免弹窗直达；首版同时支持绑定**本机应用 + QuintBar 内置高频动作** | 按物理 ANSI `keyCode` 建模避免输入法切换漂移；浮窗打开时吞掉单键不漏字、长按不连发；修饰键后台直达开启时做冲突检测，并在锁屏或 `IsSecureEventInputEnabled()` 时自动静默 |

---

## 3. 架构演进与依赖可视化

### 3.1 任务优先级与依赖 DAG

```mermaid
flowchart LR
    classDef p0 fill:#EFF6FF,stroke:#2563EB,stroke-width:2px,color:#1E3A8A;
    classDef gate fill:#F3E8FF,stroke:#7C3AED,stroke-width:2px,color:#4C1D95;

    subgraph S1["阶段一：R09 原位升级显示器与屏幕助手 (1.65 h)"]
        T1_1["T1.1 硬件指纹、三层异步调光与夜览桥接 (P0 · 0.55h)"]:::p0
        T1_2["T1.2 全屏分辨率/刷新率与 15s 自动回滚控制器 (P0 · 0.55h)"]:::p0
        T1_3["T1.3 统一显示器工作台界面与单测 (P0 · 0.55h)"]:::p0
        T1_1 --> T1_2 --> T1_3
    end

    subgraph S2["阶段二：R04 双模键位直达与键帽浮窗 (1.65 h)"]
        T2_1["T2.1 物理键位拓扑、绑定存储与冲突检测 (P0 · 0.50h)"]:::p0
        T2_2["T2.2 浮窗单键拦截与修饰键直达双模控制器 (P0 · 0.60h)"]:::p0
        T2_3["T2.3 可视化键帽编辑/启动视图与单测 (P0 · 0.55h)"]:::p0
        T2_1 --> T2_2 --> T2_3
    end

    subgraph S3["阶段三：状态栏/壳层打通与真机终验 (0.95 h)"]
        T3_1["T3.1 工作台、状态栏快捷调光与热键查询接入 (P0 · 0.50h)"]:::p0
        T3_2["T3.2 独立审计、5档SDK门禁与双屏真机验收 (P0 · 0.45h)"]:::gate
        T3_1 --> T3_2
    end

    T1_3 --> T3_1
    T2_3 --> T3_1
```

### 3.2 R09 三层亮度路由与 15 秒显示模式回滚时序

```mermaid
sequenceDiagram
    autonumber
    participant User as "用户 / 状态栏 / 热键"
    participant Ctrl as "DisplayModeController (@MainActor)"
    participant DDC as "DisplayDDCActor (后台隔离)"
    participant CG as "CoreGraphics / DisplayServices"

    User->>Ctrl: "调节指定屏幕（或鼠标所在屏）亮度 / 暖色"
    alt "DisplayServicesCanChangeBrightness == true (内建屏 / Apple 屏)"
        Ctrl->>CG: "DisplayServicesSetBrightness(displayID, level)"
    else "外接显示器已探测支持 IOAVService DDC/CI"
        Ctrl->>DDC: "setLuminance(displayID, percent) (节流合并)"
        DDC->>CG: "IOAVServiceWriteI2C(0x37, 0x51, VCP 0x10)"
    else "DDC 超时或不支持 (如 HDMI 适配器 / OSD 关闭)"
        Ctrl->>CG: "CGSetDisplayTransferByFormula (软件调暗 + 暖色曲线 + 0600 恢复哨兵)"
    end

    User->>Ctrl: "切换目标分辨率 (HiDPI/1x) 或刷新率 (Hz)"
    Ctrl->>CG: "快照原 ioDisplayModeID -> CGConfigureDisplayWithDisplayMode(.permanently)"
    Ctrl-->>User: "弹出 15 秒倒计时确认条（回车保留 / Esc 立即还原）"
    alt "15 秒内未确认或点击还原"
        Ctrl->>CG: "自动切回原 CGDisplayMode，防止黑屏失联"
    end
```

### 3.3 R04 双模键位直达触发时序

```mermaid
sequenceDiagram
    autonumber
    participant Key as "全局呼出键 / 修饰键直达"
    participant Panel as "KeyLauncherPanel (.nonactivatingPanel)"
    participant Ctrl as "KeyLauncherController"
    participant Target as "NSWorkspace / ToolCommandDispatcher"

    alt "模式一：Leader 呼出键帽浮窗 → 单键启动"
        Key->>Ctrl: "togglePanel()"
        Ctrl->>Panel: "居中展示半透明物理键帽图标映射图"
        User->>Panel: "按下已绑定物理键位 (如 T / C / S，非长按重复)"
        Panel->>Ctrl: "拦截 keyDown（零字符漏入后台输入框）并立即收起浮窗"
        Ctrl->>Target: "激活/启动目标应用 或 执行 QuintBar 内置动作"
    else "模式二：修饰键 + 键位免弹窗直达 (可选开启)"
        Key->>Ctrl: "Carbon RegisterEventHotKey 回调 (校验非 SecureInput / 非录制态)"
        Ctrl->>Target: "后台直接激活/启动目标应用 或 执行内置动作"
    end
```

---

## 4. 原子任务零歧义实施细则

### 4.1 `T1.1` R09 显示器硬件指纹模型、三层异步亮度/暖色引擎与系统夜览桥接
1. **精确目标文件**：新建 `Display/DisplayAssistantTypes.swift`、`Display/DisplayBrightnessEngine.swift`。
2. **现状病灶**：现有 `Display/` 仅处理分辨率覆盖，无法调节内外屏亮度与护眼色温；且外接屏 `IOAVServiceReadI2C` 在不支持 DDC 的链路上单次阻塞约 `6s`，若放主线程会导致应用假死。
3. **零歧义实施步骤**：
   - `DisplayHardwareFingerprint`：组合 `vendorID`、`productID`、`serialNumber` 与 `isBuiltin` 生成稳定持久化键（如 `builtin-0610-a05e` 或 `ext-61a9-27a1-112`），绝不依赖屏幕排列下标；
   - `DisplayDDCActor`（独立 `actor`）：封装 `IOAVServiceCreateWithService`、`IOAVServiceWriteI2C`、`IOAVServiceReadI2C`（VCP `0x10` 亮度读写），每个硬件连接会话仅异步探测一次并缓存结果，支持手动点击「重测硬件 DDC」刷新缓存；
   - `DisplayBrightnessEngine`：按 `DisplayServices`（原生硬件背光）→ `DisplayDDCActor`（外接硬件 DDC）→ `CGSetDisplayTransferByFormula`（软件 Gamma 调暗，亮度下限保护 `0.20` 防止彻底黑屏盲操作，叠加可选暖色温系数 `warmth` 衰减蓝/绿通道上限）路由；软件 Gamma 激活时写入 `~/Library/Application Support/QuintBar/DisplayAssistant/gamma-active.json`（`0700`/`0600`），应用退出或重置时调用 `CGDisplayRestoreColorSyncSettings()`；
   - `SystemNightShiftBridge`：动态加载 `CoreBrightness.framework` `CBBlueLightClient`，安全读写系统「夜览」开关与色温强度。
4. **避坑与约束**：严禁使用未公开结构体的硬编码内存偏移而无符号检查；`CoreBrightness` 缺失或签名受限时优雅降级为每屏独立暖色 Gamma，绝不崩溃。
5. **可复制验收门禁**：`bash Display/Tests/run.sh`（校验指纹稳定性、Gamma 传输曲线数学边界与防全黑下限、三层后端选择优先级）。

### 4.2 `T1.2` R09 全显示器分辨率/刷新率目录及 15 秒超时自动回滚事务控制器
1. **精确目标文件**：新建 `Display/DisplayModeCatalog.swift`，原位升级 `Display/DisplayModeController.swift`。
2. **现状病灶**：`DisplayModeController.swift:83` 对 `preset == nil` 的显示器直接跳过模式枚举（`let metrics = preset == nil ? [] : ...`），导致除 `MSI MD342CQP` 外的所有显示器均无法切换分辨率或修复 `30Hz` 刷新率。
3. **零歧义实施步骤**：
   - `DisplayModeCatalog.buildGroups(from:panelPixelSize:)`：过滤 `isUsableForDesktopGUI()`，按 `(width, height, isHiDPI)` 聚合所有可用刷新率（降序排列），自动识别推荐/原生比例档位；
   - 在 `DisplayModeController` 中新增选中屏幕 `selectedDisplayID`、分辨率/刷新率切换方法 `applyDisplayMode(displayID:width:height:isHiDPI:refreshRate:)`，切换前记录 ` rollbackContext` 并启动 `15s` 倒计时每秒更新 `pendingConfirmation`；提供 `confirmDisplayModeChange()` 与 `revertDisplayModeChange()`；
   - 新增 `adjustBrightnessForMouseScreen(by delta: Double)` 与 `toggleNightShift()` 供全局热键、键位直达与状态栏调用。
4. **避坑与约束**：100% 保留原有 `DisplayHiDPIPreset.msiMD342CQP` 的 `switchClearMode`、`installOverride`、`restoreOriginalOverride` 方法签名与行为。
5. **可复制验收门禁**：`bash Display/Tests/run.sh`（验证多分辨率/HiDPI/多刷新率聚合排序、15 秒倒计时超时自动调用回滚闭包、手动确认取消回滚）。

### 4.3 `T1.3` R09 统一「显示器」工作台操控界面与单测
1. **精确目标文件**：原位升级 `Display/DisplaySettingsView.swift`、`Display/Tests/main.swift`、`Display/Tests/run.sh`。
2. **现状病灶**：未连接 `MSI MD342CQP` 时页面主体只显示「没有匹配的已适配显示器」空白提示，且旧按钮未使用最新 `WorkbenchColors` 体系。
3. **零歧义实施步骤**：
   - 顶部若存在 15 秒待确认切换，醒目置顶暖琥珀色倒计时确认卡（「保留此显示设置」+「立即还原 (`Ns`)」）；
   - 第一区「显示器选择卡片带」：横向/网格展示所有在线屏幕（主屏徽标、HiDPI 徽标、当前逻辑尺寸与刷新率、当前调光通道类型徽标）；
   - 第二区「亮度与夜晚护眼」：当前屏幕亮度滑杆（诚实显示 `原生硬件背光` / `外接 DDC/CI 硬件亮度` / `软件调暗`，DDC 未响应时附「重新探测 DDC」按钮）+ 系统夜览开关/单屏暖色滑杆；
   - 第三区「分辨率（清晰缩放）与刷新率」：HiDPI 清晰缩放与标准 1× 分段过滤 + 逻辑分辨率网格/列表 + 当前分辨率可用刷新率胶囊（如 `120 Hz` / `60 Hz` / `30 Hz`）；
   - 第四区（条件呈现 / 折叠高级区）：保留 `MSI MD342CQP` 等需要写入 `/Library/Displays/Contents/Resources/Overrides` 的「2× 清晰放大系统覆盖」完整管理卡片。
4. **避坑与约束**：所有胶囊文字单行锁定（`.lineLimit(1).fixedSize(horizontal: true, vertical: false)`），次级按钮统一 `.workbenchSecondaryButton()`。
5. **可复制验收门禁**：`bash Display/Tests/run.sh` 全部断言 0 失败、`-warnings-as-errors` 零告警。

### 4.4 `T2.1` R04 物理 ANSI 键位拓扑建模、应用/内置动作绑定存储与冲突检测
1. **精确目标文件**：新建 `KeyLauncher/KeyLauncherTypes.swift`、`KeyLauncher/KeyLauncherStore.swift`。
2. **现状病灶**：尚无物理键位图应用/动作直达模型，且直接注册组合键易与截图、录屏、改键规则或系统快捷键静默冲突。
3. **零歧义实施步骤**：
   - 定义标准 5 行物理键帽布局 `KeycapLayout.ansiRows`（`F1–F12`、数字行 `1–0 - =`、`Q–P [ ]`、`A–L ; '`、`Z–M , . /`，每个键帽含 `keyCode: UInt16`、标准键帽文案与相对宽度权重）；
   - `KeyLauncherBinding`：存储 `keyCode: UInt16`、`target: KeyLauncherTarget`（`.application(...)` 或 `.builtinAction(...)`）、`directEnabled: Bool`；使用 `UserDefaults`（`keyLauncher.config.v1`）JSON 持久化；
   - 冲突检查器 `KeyLauncherConflictChecker`：当开启「修饰键 + 键位」直达时，比对全局保留快捷键、`KeyboardRules` 及系统常见保留键（如 `⌘Tab`、`⌘Space`、`⌃⌘Q`），给出精确冲突说明。
4. **避坑与约束**：`Fn`、`Caps Lock`、`Esc`（保留给关闭浮窗）、`Return`、`Delete` 不开放为单键绑定槽位，防止误锁死面板交互。
5. **可复制验收门禁**：`bash KeyLauncher/Tests/run.sh`（验证 5 行键位表无重复 keyCode、配置序列化迁移、应用缺失检测与冲突检出）。

### 4.5 `T2.2` R04 双模触发控制器与居中无边框键帽浮窗
1. **精确目标文件**：新建 `KeyLauncher/KeyLauncherController.swift`、`KeyLauncher/KeyLauncherPanel.swift`。
2. **零歧义实施步骤**：
   - `KeyLauncherPanel`：`NSPanel`（`styleMask: [.nonactivatingPanel, .borderless]`、`level: .floating`、`collectionBehavior: [.moveToActiveSpace, .fullScreenAuxiliary]`），支持全屏应用上方直接呼出；
   - 浮窗开启时，`onKeyEvent` 拦截 `keyDown`：`keyCode == 53`（Esc）关闭浮窗并恢复原前台焦点；命中已绑定 `keyCode` 且 `!event.isARepeat` 时立即关闭浮窗并触发目标；命中未绑定键时轻提示或按配置保持/关闭，绝不将按键泄漏给底层窗口；
   - 后台直达模式：复用 `HotKeySlotRegistrar` 协议实现差分热键注册，在 `IsSecureEventInputEnabled()` 或 `ShortcutRecorder.isRecording` 时静默跳过。
3. **可复制验收门禁**：`bash KeyLauncher/Tests/run.sh`（使用 Mock `HotKeySlotRegistrar` 验证开关切换零残留注销、长按去重、安全输入拦截与浮窗单键分发）。

### 4.6 `T2.3` R04 可视化物理键帽面板视图与模块单测
1. **精确目标文件**：新建 `KeyLauncher/KeyLauncherView.swift`、`KeyLauncher/Tests/main.swift`、`KeyLauncher/Tests/run.sh`。
2. **零歧义实施步骤**：
   - 共享一套高质感物理键帽组件 `PhysicalKeymapCanvasView`（区分「工作台编辑模式」与「悬浮极速启动模式」）：
     - 已绑定键帽：左上角精致键名微标（如 `T`）、中央真实应用图标或内置动作主题色图标、底部单行应用/动作简称；
     - 未绑定键帽：编辑模式下悬停显示 `+ 绑定`，点击弹出带搜索框的「选择本机应用 / QuintBar 内置动作」Popover（支持一键清除、重新定位缺失应用、单键独立开关修饰键直达）；悬浮启动模式下未绑定键帽降噪暗化，突出已绑定热区；
   - 工作台顶部配置卡提供：「呼出键帽浮窗快捷键」录制器、「立即打开键帽浮窗预览」按钮、「启用修饰键免弹窗直达」开关与修饰键组合选择胶囊（`⌃⌥` / `⌥` / `⌃` / `⌃⇧`）。
3. **可复制验收门禁**：`bash KeyLauncher/Tests/run.sh` 全部断言 0 失败、离屏渲染双模式视图通过、`-warnings-as-errors` 零告警。

### 4.7 `T3.1` 工作台、状态栏快捷调光护眼入口、快捷工具与热键冲突查询全链路接入
1. **精确目标文件**：`Scripts/sources.sh`、`App/Shell/ToolModel.swift`、`App/Shell/ControlCenter.swift`、`App/Shell/AppDelegate.swift`、`App/Shell/AppDelegate+Menus.swift`、`App/Shell/QuickActions.swift`、`App/Shell/ToolCommandDispatcher.swift`、`App/MenuBar/MenuBarExpansion.swift`、`App/Monitor/MonitorToolsView.swift`、`Gestures/GestureBindings.swift`、`QuickTools/QuickSearch.swift`、`Shortcuts/ShortcutEvidence.swift`、`Shortcuts/ShortcutInspectorView.swift`、`test.sh`、`docs/todo/README.md`、`docs/designs/SITEMAP.md`、`docs/ARCHITECTURE.md`。
2. **零歧义实施步骤**：
   - `ToolPage` 新增 `.keyLauncher`（「键位直达」，置于侧栏「输入」分组 `快捷工具` 下方）；`.display` 保持单一入口零重复，文案升级为多显示器亮度、分辨率、刷新率与护眼集中控制；
   - 状态栏快捷调光接入（零新增常驻图标）：
     - 在状态栏扩展面板 `MonitorToolsView` / `MenuBarExpansion` 中集成紧凑「当前屏幕亮度滑杆 + 夜览一键切换 + 打开显示器设置」控制条；
     - 在状态栏右键菜单「窗口与桌面」分组提供「显示器与屏幕亮度…」及快捷「切换夜览」菜单项；
   - `QuintBarCommandKind` 新增 `.keyLauncher`（「呼出键位直达」）、`.displayBrightnessUp`（「调亮当前屏幕」）、`.displayBrightnessDown`（「调暗当前屏幕」）、`.toggleNightShift`（「切换夜晚护眼」），并同步接入 `ShortcutInspectorView` 冲突扫描与 `QuickBuiltinTool`（`⇧⌘K` 可搜「键位直达」「屏幕助手」「亮度」「夜览」）。
3. **可复制验收门禁**：`Display`、`KeyLauncher`、`QuickTools`、`Shortcuts`、`MenuBarExpansion`、`Recent` 单测及 `--without-gestures --without-fans --without-finder` 裁剪编译全部绿灯。

### 4.8 `T3.2` 独立安全/并发审校、5 档 SDK 全门禁、`v0.2.69` 签名实装与双屏真机验收
1. **实施与验收步骤**：
   - 启动只读 `research` Subagent 专项审计：`IOAVService` 后台线程安全、Gamma 下限保护与退出恢复、15 秒分辨率回滚可靠性、`KeyLauncher` 安全输入防绕过与热键无泄漏注销；
   - 执行 macOS `13 / 14 / 15 / 26 / 27` 5-SDK `-warnings-as-errors` 全量类型检查与所有模块单测；
   - 递增 `VERSION` 至 `0.2.69`，更新 `CHANGELOG.md`，同步本开发计划台账至 `8/8 (100.0%)`，构建并安装 `/Users/wangjian/Applications/QuintBar.app`；
   - 在真机双屏环境（内建视网膜屏 + 外接 4K `Mi Monitor`）端到端实测并采集 Retina 窗口截图核验 UI 品质。

---

## 5. 执行过程设计微调与无缝交接日志

| 时间 (UTC+8) | 任务 ID | 变更与决策摘要 | 实测验收证据 | 下一待办指针 |
| --- | --- | --- | --- | --- |
| `2026-12-27 11:12` | `INIT` | 基于本机双屏硬件实测与用户确认的 D1–D4 决策建立 R09（原位融合显示器）+ R04（双模键位直达）开发计划 | 8 个末级叶子任务建模完成（预计总计 4.25 AI 工时） | `T1.1` |
| `2026-12-27 11:23` | `T1.1` | 完成显示器硬件指纹模型、三层异步亮度/暖色引擎与 CoreBrightness 系统夜览运行时类型编码校验桥接 | PASS: bash Display/Tests/run.sh（硬件指纹稳定性、DisplayServices/后台IOAVService DDC/Gamma三层调光路由、0.22防黑屏下限与DDC校验和通过） | `T1.2` |
| `2026-12-27 11:23` | `T1.2` | 完成全显示器模式枚举目录、15 秒超时自动回滚事务控制与既有 MSI MD342CQP 系统覆盖无损兼容 | PASS: bash Display/Tests/run.sh（全显示器HiDPI/1x分辨率与降序刷新率聚合、15s倒计时超时自动回滚与光标所在屏幕步进调光通过） | `T1.3` |
| `2026-12-27 11:23` | `T1.3` | 完成原位升级的「显示器与屏幕助手」工作台视图与状态栏快捷调光条组件 | PASS: bash Display/Tests/run.sh（统一显示器工作台界面、状态栏快捷调光条组件与全量单测 0 告警通过） | `T2.1` |
| `2026-12-27 11:24` | `T2.1` | 完成物理 ANSI 59 键拓扑建模、应用/内置动作稳定存储与跨模块冲突检测器 | PASS: bash KeyLauncher/Tests/run.sh（5行59键物理ANSI拓扑、JSON持久化归一化、缺失应用降级与热键冲突检测通过） | `T2.2` |
| `2026-12-27 11:24` | `T2.2` | 完成双模触发控制器与居中无边框毛玻璃键帽浮窗 | PASS: bash KeyLauncher/Tests/run.sh（无边框浮窗单键防漏字/防连发、Carbon KYLN 差分注册注销与 Secure Input 静默保护通过） | `T2.3` |
| `2026-12-27 11:24` | `T2.3` | 完成可视化物理键帽面板 UI、应用/动作绑定选择器弹窗与独立模块单测 | PASS: bash KeyLauncher/Tests/run.sh（工作台编辑模式与悬浮启动模式双视图离屏挂载及全量断言 0 告警通过） | `T3.1` |
| `2026-12-27 11:34` | `T3.1` | 完成主工作台、状态栏快捷调光条、快捷工具、快捷键冲突自检与空闲更新守卫全链路接线并通过 5-SDK 编译矩阵 | 接入 Scripts/sources.sh、ToolModel、ControlCenter、AppDelegate+Menus、DisplayMenuBarQuickStrip、QuickTools、Shortcuts 与 UpdateReadiness，通过 5-SDK (13/14/15/26/27) + 裁剪矩阵 -warnings-as-errors 检查 | `T3.2` |
| `2026-12-27 11:56` | `T3.2` | 完成独立安全/并发审计闭环、5-SDK + 全量单测门禁、v0.2.69 打包安装与双屏真机端到端 Retina 实测验收 | 完成独立 Subagent 安全/并发审计并修复全部 7 项风险（DisplayDDCActor 单消费者最新值合并节流、CBBlueLightClient NSGetSizeAndAlignment 边界校验、升级硬件背光自动清残留 Gamma、分辨率试用期 .forAppOnly 会话保护、KeyLauncher 录制转发与差分热键注册）；通过 5-SDK (13/14/15/26/27) + 裁剪矩阵及全量单测；升级 v0.2.69 安装至 ~/Applications/QuintBar.app 并通过双屏（Mi Monitor 4K + 内建视网膜屏）真机 Retina 实测验收 | `已完成` |
