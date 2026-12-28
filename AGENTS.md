# QuintBar 项目级协作规范

## 版本号管理规则

- 每次升级构建/发布新版本时，**自动递增 `VERSION` 文件中的小版本号（Patch，即 `X.Y.Z` 中的 `Z`）**。
- **大版本号（Major `X`）与次版本号（Minor `Y`）由用户显式指定**，严禁擅自修改。

## 双端自动部署规范（MacBook + Mac mini）

- **默认触发时机**：每次改动完成、通过验证并需要用户体验/确认效果时，**无需等待再次提醒**，自动将最新版本部署到两台 macOS 设备：
  1. **本机 MacBook**（`MacBook Pro 26`）：安装路径 `~/Applications/QuintBar.app`（本地证书 `QuintBar Signing`），直接执行 `./build.sh && ./Scripts/install.sh`。
  2. **远端 Mac mini**（SSH 别名 `macmini` / `q2099-beijing`，`Robin的Mac mini`）：安装路径 `/Applications/QuintBar.app`（专用证书 `QuintBar Local Code Signing 633fee11`，仓库 `~/workspace/quintbar`）。**严禁直接拷贝 MacBook 的 `QuintBar.zip` 覆盖**（签名证书不同会导致系统权限与 TCC 连续性失效）；必须先推送或同步代码至 `macmini` 的 `~/workspace/quintbar`，再在 `macmini` 本机执行 `./build.sh && ./Scripts/install.sh`。
- **SSH 钥匙串锁定处理**：若非交互式 SSH 下 `macmini` 提示「请先解锁登录钥匙串」，不要绕过凭证检查或强行重签；保留已拉取的新源码并提示用户在 `macmini` 本地终端（或已解锁钥匙串后）执行 `cd ~/workspace/quintbar && ./build.sh && ./Scripts/install.sh`。
- **部署后核验**：两台设备分别核验 `CFBundleShortVersionString`、`CFBundleVersion`、`codesign --verify --deep --strict` 与 `pgrep -lf QuintBar`（主程序、Finder 扩展、手势核心等）。
