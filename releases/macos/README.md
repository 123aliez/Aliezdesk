# AliezDesk macOS 安装包

[下载 AliezDesk 1.5.4 通用版（Apple Silicon）](https://github.com/123aliez/aliezdesk/releases/download/v1.5.4/aliezdesk-1.5.4-macos-aarch64-generic.dmg)

打开 DMG，将 `AliezDesk.app` 拖入 `Applications`。此版本适用于 Apple Silicon（arm64），最低系统版本为 macOS 12.3。应用采用 ad-hoc 临时签名，尚未经过 Apple 公证。首次运行及屏幕录制、辅助功能授权请参考[本机编译与安装说明](../../docs/aliez/BUILD-macos-local.md)。

通用版未内置自建服务器地址或公钥。可以通过 Tailscale 或局域网 IP 直连，也可以在 **设置 → 网络** 填写自己的服务器配置。

## 文件校验

- 文件为 `aliezdesk-1.5.4-macos-aarch64-generic.dmg`，大小为 33,066,398 字节。
- SHA-256 为 `5987bb0216fc4031a7bcec40b3456f1f905c9e55d74ccf606b72b770b74c1e65`。

将 Release 的 [SHA256SUMS](https://github.com/123aliez/aliezdesk/releases/download/v1.5.4/SHA256SUMS) 与 DMG 放在同一目录，然后用下面的命令校验已下载的文件。

```bash
shasum -a 256 -c --ignore-missing SHA256SUMS
```

## 本次构建记录

- 构建日期为 2026-12-19（America/Los_Angeles），源码提交为 `fe0394eb160c7ed474bcc33e10090f87403a9443`。
- 构建工具为 Xcode 27.3（27C47）、Rust 1.81.0、Flutter 3.44.9 和 Dart 3.12.2。
- 使用 `./build.py --flutter --hwcodec --unix-file-copy-paste --screencapturekit` 在本机编译。构建环境未设置 `ALIEZ_RENDEZVOUS_SERVER` 和 `ALIEZ_RS_PUB_KEY`。
- 按[本机编译说明](../../docs/aliez/BUILD-macos-local.md)临时应用 Flutter 兼容补丁和 macOS 12.3 部署设置，沿用接口定义一致的本地 bridge 文件。

## 验证结果

- `hdiutil verify` 通过。只读挂载后检查了 `/Applications` 安装链接和应用的临时签名，主程序返回版本 `1.5.4`。
- 主程序、后台 `service` 和 `liblibrustdesk.dylib` 均为 arm64，动态库链接未指向本机用户目录。
- 扫描包内文件并确认原自建服务器域名和公钥未写入，通用版服务器和公钥占位符存在。Release 附件的 SHA-256 与本地 DMG 一致。
- 远程连接、文件传输和 macOS 12.3 真机运行尚未验证。
