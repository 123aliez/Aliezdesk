<p align="center">
  <img src="res/128x128@2x.png" width="128" alt="AliezDesk 图标"><br>
  <b>AliezDesk</b><br>
  连自己设备用的远程桌面，配合 Tailscale 直连，不需要服务器
</p>

> [!NOTE]
> AliezDesk 是基于 [RustDesk](https://github.com/rustdesk/rustdesk) 1.5.5 修改的**非官方**个人自用版本，与 RustDesk 官方没有关联。请只用它连接你自己的、或已获得授权的设备。

## 这是什么

AliezDesk 的定位很简单：**在外面用自己的电脑，远程操作家里或公司的电脑**（目前支持 Windows 与 macOS，暂不支持安卓）。

它不内置也不依赖任何服务器。你的设备都装上 [Tailscale](https://tailscale.com)（一个把自己的设备组成私人网络的工具），AliezDesk 用 Tailscale 分配的 `100.x` 地址直接连接：

- **延迟低**：Tailscale 能打通时，两台设备点对点直连，不绕道任何中转服务器。
- **不花钱**：不用买 VPS，不用搭 ID 服务器。
- **更安全**：只有你 Tailscale 网络里的设备能访问，外人连不到，连接还要访问密码。
- **没有隐私顾虑**：安装包里不含任何服务器地址，也不会连 RustDesk 官方服务器检查更新。

如果你要帮陌生人远程、或者需要用 ID 连接，请直接使用 [RustDesk 官方版](https://github.com/rustdesk/rustdesk)。

## 支持的平台

| 平台 | 安装包 | 常见用法 |
|---|---|---|
| Windows 10/11 x64 | `aliezdesk-1.5.4-x86_64.exe` | 被控端、控制端 |
| macOS 12.3+（Apple Silicon） | [`aliezdesk-1.5.4-macos-aarch64-generic.dmg`](https://github.com/123aliez/aliezdesk/releases/download/v1.5.4/aliezdesk-1.5.4-macos-aarch64-generic.dmg) | 被控端、控制端 |
| Android | 暂不支持 | — |

安装包在 [Releases](../../releases) 页面下载，也可以按下面的文档自己编译。

## 和 RustDesk 官方版的区别

- **通用客户端**：不内置服务器，“未就绪”状态可以忽略，不影响 IP 直连。需要的话也可以在设置 → 网络里填自己的 ID 服务器。
- **拖拽快速传文件**：控制 Windows 或 Mac 时，在对方电脑上把文件拖到屏幕右下角弹出的投放区，就会发回控制端，自动下载到 `下载/AliezDesk`。
- **会话内免密传文件**：已经在远程控制时，打开文件传输不用再输一次密码。
- **Mac 被控时不外放声音**：控制端能听到 Mac 的声音，Mac 本机喇叭保持安静（需要 macOS 14.2 或更新）。
- **关闭检查更新**：不会连官方服务器。

## 三步上手

以“外出用笔记本控制家里的电脑”为例：

1. **所有设备装 Tailscale**，用同一个账号登录，打开连接。
2. **被控电脑上**：安装并打开 AliezDesk，到设置 → 安全，打开 **“允许 IP 直接访问”**，再设置一个足够强的固定密码。
3. **控制端电脑上**：打开 AliezDesk，在“控制远程桌面”里输入被控电脑的 Tailscale 地址（`100.x.x.x`），点连接，输入密码。

让被控电脑随时能连上：

- **不要让它睡眠**。Mac：系统设置 → 能源，打开“显示器关闭时防止自动进入睡眠”和“唤醒以供网络访问”。
- **Tailscale 和 AliezDesk 设成开机自启**。AliezDesk 安装后后台服务会自动运行，锁屏状态下也能连。
- **想确认是不是直连**：执行 `tailscale ping 对方的100.x地址`，结果里出现 `via DERP` 说明在走 Tailscale 的中转服务器，延迟会偏高，常见于移动热点或复杂 NAT 网络。

## 各平台注意事项

- **macOS**：安装包没有苹果开发者签名。第一次打开被拦截时，执行 `xattr -cr /Applications/AliezDesk.app` 再打开。在 系统设置 → 隐私与安全性 里授权“屏幕与系统录音”“辅助功能”“输入监控”。
- **Windows**：安装包没有代码签名，SmartScreen 拦截时点“更多信息 → 仍要运行”。建议在程序里点“安装”，这样开机自启、锁屏也能控制。

## 自己编译

| 平台 | 文档 |
|---|---|
| 总览、云端编译（GitHub Actions） | [docs/aliez/BUILD.md](docs/aliez/BUILD.md) |
| macOS（Apple Silicon 本机） | [docs/aliez/BUILD-macos-local.md](docs/aliez/BUILD-macos-local.md) |
| Windows（本机，需要 WSL） | [docs/aliez/BUILD-windows-local.md](docs/aliez/BUILD-windows-local.md) |

默认编出来的都是通用客户端。只有给自己用时，才按文档把自己的服务器编进去，这样的安装包不要公开发布。

## 许可证

和 RustDesk 一样，使用 [GNU AGPL-3.0](LICENCE) 许可证。修改后的完整源代码就在本仓库。

本项目基于 RustDesk 的工作，感谢 RustDesk 的作者和贡献者。
