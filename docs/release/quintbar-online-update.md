# QuintBar 在线升级与公开分发手册

## 0. GitHub 源码更新

推送到 `main` 后，`.github/workflows/source-release.yml` 校验源码包和升级助手，生成并验证 GitHub 构建来源证明。只有仍在 `main` 顶端的提交可以更新 Latest。一次推送多个提交时发布最后一次提交。发布失败时检查 Actions，未发布的同一提交可重跑。

发布新版本时按项目规范递增 `VERSION` 的修订号，主版本号和次版本号由维护者明确指定。写入 `VERSION` 的提交使用该版本，未再修改 `VERSION` 时，主分支第一父链上的每个后续提交会增加一个修订号，合并提交只计一次。用 `Scripts/version.sh` 和 `Scripts/version.sh --build` 分别查看精确版本和构建号。Release 附件 `QuintBar-Source.zip` 中的 `SOURCE_VERSION` 和 `SOURCE_REVISION` 锁定版本与来源提交。

正式版本采用 `M.N.P` 三段十进制格式，每段为 0 至 9999，不允许前导零、预发布后缀或附加元数据。正式源码包与更新器最低接受 `0.2.0`，早期 `0.1.x` Git 版本仍可本地构建。构建号为 `(M × 10000 + N) × 10000 + P`。修订号超出 9999 时停止构建。使用 `bash Scripts/FirstInstallTests/VersionLine/run.sh` 验证基线、归档、序号和格式边界。

**升级前先核对安装位置**。在线更新和[升级助手](https://github.com/fengyueyugu/quintbar/releases/latest/download/QuintBar-Upgrade.zip)适用于 `~/Applications/QuintBar.app` 的本地源码版，需要访问 GitHub 和 Sigstore。旧版无法直接更新时，保存工作并退出旧版，解压升级助手并运行 `bash QuintBar-Upgrade.command`。若安装在 `/Applications`，按[原位置升级说明](../../README.md#升级已有应用)使用新版源码构建并安装。

本地源码版从 GitHub Releases 的 QuintBar-Release.json 发现新版本，点击后验证下载摘要与 Sigstore 证明，限定仓库、工作流、main 引用、源提交与 GitHub 托管构建器。源码包在临时目录编译，复用本机签名。更新备份位于 `~/Library/Application Support/QuintBar/Rollback/`。见[源码版发行说明](source-release-notes.md)。

以下为独立的正式二进制分发设计，仍需 Apple Developer ID、Apple 公证和发布链路验收。

## 1. 渠道与 Bundle ID 隔离

| 渠道 | 主程序 Bundle ID | Finder 扩展 Bundle ID | 签名要求 | 更新源 (`SUFeedURL`) |
| --- | --- | --- | --- | --- |
| `stable` | `com.dockerun.quintbar` | `com.dockerun.quintbar.finder` | Developer ID Application + Hardened Runtime + Apple 公证 | `https://dockerun.com/quintbar/releases/stable/appcast.xml` |
| `staging` | `com.dockerun.quintbar.staging` | `com.dockerun.quintbar.staging.finder` | Developer ID Application + Hardened Runtime + Apple 公证 | `https://dockerun.com/quintbar/releases/staging/appcast.xml` |
| `developer` | `com.dockerun.quintbar.dev`（兼容 `local.quintbar.app`） | `com.dockerun.quintbar.dev.finder` | 本机自用或临时签名 | GitHub 源码通道（local.quintbar.app） |

- **首次切换引导**：已安装旧 `local.quintbar.app` 的用户需手动下载安装一次首个带更新器的正式公证包（`com.dockerun.quintbar`），并按 macOS 提示重新授予辅助功能、屏幕录制与 Finder 扩展权限；此后正式版升级均以同一 Team 与 Bundle ID 连续继承。

## 2. Sparkle 2 与在线自愈策略

- 锁定 Sparkle `2.10.1`（见 `Scripts/Release/sparkle.lock.json`）。
- 正式包启用 `SURequireSignedFeed=true`、`SUVerifyUpdateBeforeExtraction=true`、`SUEnableAutomaticChecks=true`、`SUAutomaticallyUpdate=true`、`SUScheduledCheckInterval=86400`。
- **在线自愈**：不设置 `SUSignedFeedFailureExpirationInterval=0`，保留 Sparkle 2 默认 20 天（`1728000` 秒）有限过期窗口，防止 EdDSA 私钥损坏或轮换异常导致存量客户端永久锁死。

## 3. 签名、风扇校验与公证顺序

1. 先以 `Scripts/Release/probe-host.sh` 只读探针核实 `ubuntu@dockerun.com` 站点与 443 路由；
2. 由内到外签 Sparkle 嵌套组件、`QuintBarTouch`、`QuintBarFan`；
3. **签完 `QuintBarFan` 后立即重新计算 `shasum -a 256` 并回写 `QuintBarFanSHA256` 到主应用 `Info.plist`**；
4. 签 `QuintBarFinder.appex` 与主应用 `QuintBar.app`；
5. 提交 `notarytool` 公证 → `stapler staple` → 重新打包 ZIP → `verify-public-artifact.sh` 验签、校验 `QuintBarFanSHA256` 与 `signing-continuity.py`。

## 4. 原子发布与撤回流程

- 发布端默认 `--dry-run`，批准后执行 `Scripts/Release/publish.sh --out <dir> --host ubuntu@dockerun.com --publish`；
- 远端 `activate-remote.sh` 持发布锁先落位 `QuintBar-<build>.zip`，再保留 `history/stable/appcast.prev.xml` 并原子切换 `public/stable/appcast.xml`；
- **撤回**：将 `history/stable/appcast.prev.xml` 原子覆写回 `public/stable/appcast.xml`（保留已上传 ZIP 供核查；已装缺陷版本的客户端通过更高构建号修复包升级，不自动降级）。
