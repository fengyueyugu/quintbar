# 003 设备互联（通用控制有线增强伴侣）设计与验证记录

> 更新日期：2026-12-25（重构基线 `v0.2.58`）<br>
> 背景需求参考：[双机跨屏原始调研稿](../advices/dual-mac-cross-screen-requirements.md)<br>
> 实现目录：`CrossScreen/`<br>
> 自动化验证：`bash CrossScreen/Tests/run.sh` · `bash CrossScreen/Tests/UI/run.sh`

## 1. 架构取舍与重构结论

经过 Mac mini + MacBook Pro 雷雳 5 实机对比验证，用户态 `CGEventTap` 捕获 + `CGAssociateMouseAndMouseCursorPosition(0)` + `CGEvent` 注入存在固有的边缘衔接感差异、偶发双屏光标同步移动，且无法直接在 macOS「系统设置 → 显示器 → 排列」中自由编排第 3 块屏幕（例如外接显示器 + 笔记本自带内屏）；同时登录 Keychain（`SecItem*`）在本地自签重装后因 `CDHash` 变化会反复触发 `SecurityAgent` 密码弹窗。

因此 `v0.2.58` 将「设备互联」收敛为 **macOS 原生「通用控制」的有线伴侣与保活控制面**：

1. **键鼠、手势与多屏编排 100% 走系统原生「通用控制」**：彻底移除 `CGEventTap` 输入捕获、`CGEvent` 注入、左右边缘接管与 ScreenCaptureKit 远端画面窗口；不需要辅助功能、输入监控或屏幕录制权限，用户直接在系统「显示器 → 排列」中拖动编排 2~3 块屏幕。
2. **双通道防断联保活（BLE + 雷雳 `bridge0`）**：
   - 双端运行周期性 BLE 广播脉冲（默认每 8 秒广播 0.5 秒）与 `AllowDuplicates` 持续扫描，缓解通用控制 `Device Lost → 45s → Device Unavailable` 近邻误判；
   - 在 `Thunderbolt Bridge`（`bridge0`）链路本地网络上通过 UDP（端口 `52444`）自动发现对端、在 TCP `52443` 建立临时 X25519 + HKDF-SHA256 + ChaCha20-Poly1305 轻量伴侣会话（免手填 IP、免 6 位配对码；生产策略严格拒绝回环、Wi-Fi 与普通局域网地址）。
3. **雷雳有线亮屏联动**：
   - 通道仅交换 `ping/pong` 心跳、`peerStatus`（屏幕点亮、锁屏、合盖、通用控制开关状态）与 `wake/wakeResult`；
   - 一端屏幕点亮且解锁时（实时读取 `CGDisplayIsAsleep` 与 `CGSessionCopyCurrentDictionary`，重连期间带 60 秒队列补发），通过雷雳通知对端执行 `IOPMAssertionDeclareUserActivity(..., kIOPMUserActiveLocal, ...)` 并在 5 秒后释放临时 assertion（MacBook 外接 Studio Display 实测 `0.30s` 点亮）。
4. **主控端专属「一键断开（带走设备前）」↔「恢复连接」**：
   - 仅 `role == .host` 可触发；
   - 断开时将本机 `ByHost/com.apple.universalcontrol` 设为 `Disable = true`、`DisableMagicEdges = true`、`AutomaticallyReconnect = false`，同步后发送 `UniversalControl.app` 监听的 Darwin 通知 `com.apple.universalcontrol.notifications.displays-preferences`，并暂停 BLE 保活与雷雳会话（不改动系统蓝牙开关，不影响无线妙控板/键盘/耳机；被控端静默待命，0% CPU、0 日志增长）；
   - 恢复时还原/开启通用控制三项开关并发送 Darwin 通知、重启保活、自动重连雷雳伴侣并发送一次唤醒脉冲点亮对端屏幕。
5. **零钥匙串弹窗**：
   - 移除全部 `SecItem*` Keychain 访问，改用与 `KeyboardFileStorage` 同模型的 `~/Library/Application Support/QuintBar/CrossScreen/device-identity.json`（目录 `0700`、文件 `0600`、`O_NOFOLLOW` 原子替换），重装或升级 QuintBar 全程 `0` 钥匙串弹窗。

## 2. 关键实现文件

- `CrossScreen/CrossScreenTypes.swift`：角色、配置（含 v1 旧配置无感迁移）、状态快照与错误定义。
- `CrossScreen/CrossScreenIdentity.swift`：`0700`/`0600` 本地文件设备标识存储（无 Keychain 依赖）。
- `CrossScreen/CrossScreenWire.swift`：临时 X25519 握手、ChaCha20-Poly1305 序列帧与屏幕/锁屏/合盖探测。
- `CrossScreen/CrossScreenTransport.swift`：`bridge0` 接口校验、TCP 监听/连接与链路本地 UDP 自动发现（`CrossScreenThunderboltDiscovery`）。
- `CrossScreen/CrossScreenSession.swift`：伴侣会话收发与 RTT 心跳。
- `CrossScreen/CrossScreenEnvironment.swift`：`ByHost` 通用控制开关检查与 Darwin 通知控制、`kIOPMUserActiveLocal` 亮屏服务、唤醒/解锁状态监听器。
- `CrossScreen/CrossScreenBLEService.swift`：双端 BLE 脉冲广播与持续扫描。
- `CrossScreen/CrossScreenSettingsStore.swift` & `CrossScreenTelemetry.swift`：偏好存储与内存环形脱敏诊断（上限 300 条）。
- `CrossScreen/CrossScreenLinkController.swift`：服务编排、自动发现重连、亮屏联动与主控端一键断开/恢复。
- `CrossScreen/CrossScreenUI.swift`：工作台「设备互联」设置页。

## 3. 验证结果（2026-12-25）

- `bash CrossScreen/Tests/run.sh`：**49 项检查，0 失败**（v1→v2 配置迁移、`0700`/`0600` 本地文件标识与路径穿越防护、`ByHost` 开关识别、生产策略拒绝回环/LAN、真实 `bridge0` 握手、密文篡改拒绝、零配置 UDP 自动发现与自动连接、解锁亮屏联动、主控端一键断开/恢复与退出保留启用态）。
- `bash CrossScreen/Tests/UI/run.sh`：**PASS**（离屏窗口挂载布局通过）。
- 真机验证（Mac mini `v0.2.58` + MacBook Pro Studio Display）：
  - 原地重装升级启动 `0` 次 `SecurityAgent` 钥匙串弹窗，`device-identity.json` 权限 `0600`；
  - `pmset displaysleepnow` → `kIOPMUserActiveLocal` 实测 **`0.30s`** 点亮 Studio Display；
  - 被控端待命期间 `0.0% CPU`、无日志增长。
