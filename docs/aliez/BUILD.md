# AliezDesk 部署与编译说明

AliezDesk 是基于 RustDesk 1.5.4 修改的自用版本，和官方版的区别如下：

- **名称**：应用名改为 AliezDesk。安卓和 macOS 的包名都改为 `com.aliez.desk`。
- **图标**：换成了自定义图标。
- **服务器**：
  - 默认编出通用客户端：不内置任何服务器，使用者在设置里自己填 ID 服务器和公钥；不填服务器时，可以用 Tailscale 等组网后的 IP 直接连接。
  - 云端编译（CI）只编通用客户端。
  - 自己本机编译时，可以用环境变量 `ALIEZ_RENDEZVOUS_SERVER`、`ALIEZ_RS_PUB_KEY` 把自己的服务器和公钥编进去，这时这两项在程序里锁定、设置里改不了。这样编出的安装包不要公开发布。
- **更新**：检查更新功能已关闭，不会连官方服务器。
- **编译流程**：官方的自动编译流程已删除，只保留 `.github/workflows/aliez-build.yml`。

## 一、需要你操作一次：填写仓库 Secrets

进入仓库 **Settings → Secrets and variables → Actions → New repository secret**，逐个添加：

| 名称 | 内容 |
|---|---|
| `ANDROID_SIGNING_KEY` | 见 `github-secrets.txt` |
| `ANDROID_ALIAS` | 见 `github-secrets.txt` |
| `ANDROID_KEY_STORE_PASSWORD` | 见 `github-secrets.txt` |
| `ANDROID_KEY_PASSWORD` | 见 `github-secrets.txt` |

`github-secrets.txt`、`aliezdesk-release.jks`（安卓签名密钥）、`id_ed25519` / `id_ed25519.pub`（服务器密钥）都不在仓库里，由 Claude 单独发给你。**这几个文件请务必备份好**：

- **安卓签名密钥丢失**：以后编译的新版本无法覆盖安装，只能先卸载旧版。
- **服务器密钥丢失或更换**：三端客户端都必须重新编译。

## 二、编译

可以在 **Actions → AliezDesk Build → Run workflow** 勾选要编译的平台。

也可以在推送代码时，在提交信息里写上 `[build android]`、`[build windows]`、`[build mac]` 或 `[build all]` 来触发。不带这些标记的推送不会编译。

| 平台 | 产物 | 大约耗时 |
|---|---|---|
| 安卓 arm64 | `aliezdesk-1.5.4-aarch64.apk` | 50 分钟 |
| Windows x64 | `aliezdesk-1.5.4-x86_64.exe` | 60 分钟 |
| macOS Apple Silicon | `aliezdesk-1.5.4-aarch64.dmg` | 40 分钟 |

额度提示：私有仓库每月免费 2000 分钟，Windows 按 2 倍计算，macOS 按 10 倍计算。三端全部编译一次大约消耗 700 分钟。

编译完成后，在运行页面底部的 Artifacts 区域下载安装包，保留 30 天。

三端都可以在自己的电脑上编译，不消耗额度：

- Mac 版：在 Apple Silicon Mac 上编译，见 [BUILD-macos-local.md](BUILD-macos-local.md)。
- Windows 版：在 Windows 电脑上编译，还要借助 WSL 里的 Ubuntu，见 [BUILD-windows-local.md](BUILD-windows-local.md)。
- 安卓版：在 Ubuntu 或 WSL 里编译，见 [BUILD-android-local.md](BUILD-android-local.md)。

## 三、部署服务器（VPS）

1. 先在 VPS 上安装 Docker。

2. 创建目录：

   ```bash
   mkdir -p ~/aliezdesk-server/data
   ```

3. 把 `id_ed25519` 和 `id_ed25519.pub` 上传到 `~/aliezdesk-server/data/`。**必须在第一次启动之前放好**，否则服务器会自己生成一对新密钥，和客户端里的公钥对不上。

4. 写入配置文件：

   ```bash
   cd ~/aliezdesk-server && cat > docker-compose.yml <<'EOF'
   services:
     hbbs:
       image: rustdesk/rustdesk-server:latest
       command: hbbs -k _
       volumes:
         - ./data:/root
       network_mode: host
       depends_on: [hbbr]
       restart: unless-stopped
     hbbr:
       image: rustdesk/rustdesk-server:latest
       command: hbbr -k _
       volumes:
         - ./data:/root
       network_mode: host
       restart: unless-stopped
   EOF
   ```

5. 启动：

   ```bash
   docker compose up -d
   ```

6. 确认服务器用的是你上传的密钥。下面这条命令应该输出 `Private key comes from id_ed25519`：

   ```bash
   docker compose logs hbbs | grep -i "key"
   ```

**放行端口**：在 VPS 防火墙和云厂商的安全组里都要放行。

| 端口 | 协议 | 用途 |
|---|---|---|
| 21115 | TCP | NAT 类型测试 |
| 21116 | TCP + UDP | ID 注册、打洞 |
| 21117 | TCP | 中继 |

`-k _` 表示强制密钥校验，只有内置了正确公钥的客户端才能连接。

**可选：限制中继带宽**。打洞失败时，画面会通过 hbbr 中继，这部分会消耗 VPS 流量。可以给 hbbr 加环境变量来限速，单位是 Mb/s：

```yaml
  hbbr:
    image: rustdesk/rustdesk-server:latest
    command: hbbr -k _
    environment:
      - SINGLE_BANDWIDTH=8    # 每个连接的上限，默认 128
      - TOTAL_BANDWIDTH=50    # 所有连接合计的上限，默认 1024
```

修改后执行 `docker compose up -d` 生效。

## 四、各端安装与授权

### 安卓

安装 APK。手机如果提示风险，在安全中心里选择信任。

被控制时需要开启这些权限：

- 屏幕投射（录屏）
- 无障碍服务
- 悬浮窗
- 允许后台运行和自启动
- 关闭电池优化

### Windows

运行 `aliezdesk-1.5.4-x86_64.exe`。可以直接使用，也可以在程序里点"安装"，安装后可以开机自启，锁屏时也能被控制。

程序没有代码签名，SmartScreen 拦截时点"更多信息 → 仍要运行"。

### macOS（M4 Mac mini）

1. 打开 dmg，把 AliezDesk 拖进"应用程序"。
2. 程序没有苹果开发者签名，首次打开会被拦截。在终端执行：

   ```bash
   xattr -cr /Applications/AliezDesk.app
   ```

   也可以右键点击应用，选择"打开"。
3. 在 **系统设置 → 隐私与安全性** 里授予"屏幕录制"和"辅助功能"权限。被控制时这两项是必需的。
4. 每次更新版本后，签名都会变化，macOS 可能要求重新授予上面两项权限。如果授权后不生效，先在列表里删除 AliezDesk 再重新添加。

## 使用建议

- 每台被控设备都在设置里设置固定强密码，并关闭一次性临时密码。
- 服务器私钥 `id_ed25519` 不要泄露。
