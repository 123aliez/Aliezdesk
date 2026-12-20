# AliezDesk Windows 安装包

[下载 AliezDesk 1.5.4（Windows x64）](https://github.com/123aliez/aliezdesk/releases/download/v1.5.4/aliezdesk-1.5.4-x86_64.exe)

通用客户端，不内置任何服务器地址与公钥，可配合 Tailscale 等局域网/组网 IP 直连使用，或在“设置 → 网络”中自行填写自建服务器。可直接双击运行，也可以在程序内点击“安装”以支持开机自启和锁屏控制。本程序未进行代码签名，如被 Windows SmartScreen 拦截，点击“更多信息 → 仍要运行”。编译与安装说明请参考[本机编译说明](../../docs/aliez/BUILD-windows-local.md)。

## 文件校验

- 文件：`aliezdesk-1.5.4-x86_64.exe`
- 大小：26,319,872 字节（25.10 MB）。
- SHA-256：`68868384ec3efa145d69e717522a8e680b11de9358bb11699e97ea432573f3c5`

在 PowerShell 中校验：

```powershell
(Get-FileHash .\aliezdesk-1.5.4-x86_64.exe -Algorithm SHA256).Hash.ToLower()
```

## 本次构建记录

- 完成日期：2026-12-20（Asia/Shanghai）。
- 源码基线：`10e446e506b81891472d81f2762c4b2542c41b21`（通用客户端配置；合入 `WindowInjection.dll` 修复 Windows 10 2004+ 隐私模式 1）。
- 工具：Visual Studio 2022 Build Tools（MSVC x64 / `v143`）、Rust 1.75.0、Flutter 3.24.5（含 RustDesk 定制 `windows-x64-release` 引擎与下拉菜单补丁）、LLVM 15.0.6、`flutter_rust_bridge_codegen` 1.80.1。
- vcpkg：`9e593bb18ea69cc5095e012465dcd675a822ed0d`（`x64-windows-static`）。
- 隐私模式组件：`rustdesk-org/RustDeskTempTopMostWindow`（commit `ecd8d6a139eee76845ea66423fb739af450fda90`）编译生成的 `WindowInjection.dll`。
- 构建命令：未设置 `ALIEZ_RENDEZVOUS_SERVER` 和 `ALIEZ_RS_PUB_KEY`，执行 `python .\build.py --portable --flutter --hwcodec --vram --skip-portable-pack`，随后重命名为 `AliezDesk.exe`、合入 `usbmmidd_v2` 驱动与 `WindowInjection.dll` 并通过 `libs/portable/generate.py` 打包为单文件程序。
- 内置服务器：无（通用客户端，保留占位值，不锁定网络设置）。

## 验证结果

- Rust 与 Flutter Windows Release 构建成功。
- 已校验 `librustdesk.dll` 仅保留占位值，不含私人服务器域名或公钥。
- 已确认打包写入 `WindowInjection.dll` 与 `usbmmidd_v2`。
- 单文件便携/安装程序打包成功，产物大小与 SHA-256 已校验。
- 同版本 `WindowInjection.dll` 隐私模式修复已在 Windows 10 22H2 实测通过。

## 分发方式

仓库仅保存校验值和本构建记录，安装包发布在 GitHub Release `v1.5.4`。
