# QuintBar 项目级协作规范

## 版本号管理规则

- 每次升级构建/发布新版本时，**自动递增 `VERSION` 文件中的小版本号（Patch，即 `X.Y.Z` 中的 `Z`）**。
- **大版本号（Major `X`）与次版本号（Minor `Y`）由用户显式指定**，严禁擅自修改。

## 双端自动部署规范（MacBook + Mac mini）

- **默认触发时机**：每次改动完成、通过验证并需要用户体验/确认效果时，**无需等待再次提醒**，自动将最新版本部署到两台 macOS 设备（两台共享同一张 `QuintBar Signing` 签名证书，`MacBook` 单次构建后经 SSH 免密分发，Mac mini 全程无需解锁钥匙串）：
  1. **本机 MacBook**（`MacBook Pro 26`）：安装路径 `~/Applications/QuintBar.app`（`Authority=QuintBar Signing`），执行 `./build.sh && ./Scripts/install.sh`。
  2. **远端 Mac mini**（SSH 别名 `macmini` / `q2099-beijing`，`Robin的Mac mini`）：安装路径 `/Applications/QuintBar.app`（已于 `0.3.2` 统一迁移为 `Authority=QuintBar Signing`）。执行：
     ```bash
     scp -o BatchMode=yes build/QuintBar.zip macmini:/tmp/QuintBar.zip && \
     ssh -o BatchMode=yes macmini 'cd ~/workspace/quintbar && ./Scripts/install.sh --from /tmp/QuintBar.zip && rm -f /tmp/QuintBar.zip'
     ```
- **部署后核验**：两台设备分别核验 `CFBundleShortVersionString`、`CFBundleVersion`、`codesign --verify --deep --strict`、`Authority=QuintBar Signing` 与 `pgrep -lf QuintBar`。
