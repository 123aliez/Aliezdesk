# 在自己的 Windows 电脑上编译 AliezDesk（x64）

这份文档把 GitHub 上的 Windows 编译流程（`.github/workflows/aliez-build.yml` 里的 `generate-bridge` 和 `windows` 两个任务）搬到本机，所用软件的版本和云端完全一致。本机编译不消耗 GitHub Actions 额度（云端编一次 Windows 版大约消耗 130–190 分钟额度）。

**适用环境**：64 位 Windows 10 或 11。

**还需要 WSL**：WSL 是 Windows 自带的 Linux 子系统，可以在 Windows 里直接运行 Ubuntu。
- **为什么要它**：接口代码（Rust 核心和 Flutter 界面之间互相调用的“翻译层”代码）不在仓库里，每次编译前都要重新生成。云端是在 Ubuntu 上生成的，这里也照做，在 Windows 上直接生成容易出现版本不一致。
- **在哪里装**：按 [安卓版文档](BUILD-android-local.md) 第一部分的第 0–6 步装好。以后想自己编安卓版，接着做第 7–9 步就行。

| 项目 | 说明 |
|---|---|
| 需要的空间 | 建议空出 100 GB：Visual Studio 约 15–25 GB，Rust 编译缓存 10–20 GB，vcpkg 依赖 5–10 GB，Flutter 约 3 GB，再加上 WSL 部分 |
| 第一次耗时 | 2–3 小时，大部分是自动下载和编译依赖库 |
| 之后再编 | 只改了代码时，一般 20–30 分钟 |

下面的命令除特别说明外，都在 **PowerShell** 里执行（开始菜单右键 → 终端），**不要**用管理员身份。每个代码块单独复制、执行，等它结束再执行下一个。

---

## 一、一次性准备（只需要做一次）

### 1. 安装 Visual Studio 2022

Visual Studio 提供 Windows 上编译 C/C++ 和 Rust 程序必需的编译器和 Windows SDK。执行下面的命令，会自动安装带“使用 C++ 的桌面开发”组件的社区版（免费）：

```powershell
winget install --id Microsoft.VisualStudio.2022.Community -e --override "--add Microsoft.VisualStudio.Workload.NativeDesktop --includeRecommended --passive --wait"
```

安装要 20–40 分钟，装完重启电脑。

### 2. 安装 Git、Python、GitHub 命令行工具和 Rust 安装器

```powershell
winget install --id Git.Git -e; winget install --id Python.Python.3.12 -e; winget install --id GitHub.cli -e; winget install --id Rustlang.Rustup -e
```

装完**关掉 PowerShell 再打开一个新的**，后面的命令才能找到这些程序。

Windows 默认的路径长度限制会让部分文件检出失败，打开 Git 的长路径支持：

```powershell
git config --global core.longpaths true
```

### 3. 安装 LLVM 15.0.6

LLVM 是一套编译器工具，生成接口代码和编译部分依赖时要用到它里面的 libclang。下载并安装云端用的 15.0.6 版：

```powershell
Invoke-WebRequest -Uri https://github.com/llvm/llvm-project/releases/download/llvmorg-15.0.6/LLVM-15.0.6-win64.exe -OutFile $env:TEMP\llvm.exe; Start-Process -Wait $env:TEMP\llvm.exe
```

安装界面里选 **Add LLVM to the system PATH for all users**，安装位置保持默认的 `C:\Program Files\LLVM`。然后告诉 Rust 去哪里找 libclang：

```powershell
[Environment]::SetEnvironmentVariable("LIBCLANG_PATH", "C:\Program Files\LLVM\bin", "User")
```

### 4. 下载仓库代码

仓库是私有的，先登录 GitHub，按提示在浏览器里授权：

```powershell
gh auth login
```

克隆到一个短路径下，路径太长会让部分依赖编译失败：

```powershell
gh repo clone 123aliez/aliezdesk C:\aliezdesk-build
```

### 5. 安装 Rust 1.75

Rust 是 AliezDesk 核心部分用的编程语言，云端的 Windows 编译用 1.75 版：

```powershell
rustup toolchain install 1.75 --component rustfmt
```

只在编译目录里使用 1.75，不影响电脑上其他 Rust 项目：

```powershell
cd C:\aliezdesk-build; rustup override set 1.75; rustc --version
```

最后一行应显示 `rustc 1.75.0`。

### 6. 安装 Flutter 3.24.5，并换成 RustDesk 定制的引擎

Flutter 是 AliezDesk 界面用的框架：

```powershell
git clone --depth 1 -b 3.24.5 https://github.com/flutter/flutter.git C:\flutter-3.24.5
```

```powershell
[Environment]::SetEnvironmentVariable("Path", "C:\flutter-3.24.5\bin;" + [Environment]::GetEnvironmentVariable("Path", "User"), "User")
```

**关掉 PowerShell 再打开一个新的**，然后下载 Windows 版要用的文件：

```powershell
flutter --version; flutter precache --windows
```

RustDesk 对 Flutter 的 Windows 引擎（负责把界面画到屏幕上的底层部分）做过修改，云端会把它换成定制版。这里也照做。整段复制执行，会校验文件指纹，不匹配就报错停止：

```powershell
cd $env:TEMP
Invoke-WebRequest -Uri https://github.com/rustdesk/engine/releases/download/main/windows-x64-release.zip -OutFile windows-x64-release.zip
if ((Get-FileHash windows-x64-release.zip -Algorithm SHA256).Hash -ne 'ec8cabf36ee4ff24c8d98de25b00e70781eb03876265aee84d0fe554a110036e') { throw 'windows-x64-release.zip: SHA-256 mismatch' }
Expand-Archive -Force -Path windows-x64-release.zip -DestinationPath windows-x64-release
Copy-Item -Recurse -Force windows-x64-release\* C:\flutter-3.24.5\bin\cache\artifacts\engine\windows-x64-release\
cd C:\aliezdesk-build
```

最后打上下拉菜单的补丁（云端也打了这个补丁）：

```powershell
git -C C:\flutter-3.24.5 apply C:\aliezdesk-build\.github\patches\flutter_3.24.4_dropdown_menu_enableFilter.diff
```

> **注意**：以后执行 `flutter upgrade` 或删掉 Flutter 缓存，定制引擎会被覆盖，到时要重做这一步。正常编译不会触发。

### 7. 安装 vcpkg

vcpkg 是 C/C++ 库管理工具，用来编译 opus、libvpx、aom 等音视频库。要固定在和云端相同的版本：

```powershell
git clone https://github.com/microsoft/vcpkg.git C:\vcpkg; cd C:\vcpkg; git checkout 9e593bb18ea69cc5095e012465dcd675a822ed0d; .\bootstrap-vcpkg.bat -disableMetrics; cd C:\aliezdesk-build
```

```powershell
[Environment]::SetEnvironmentVariable("VCPKG_ROOT", "C:\vcpkg", "User")
```

### 8. 检查环境

**关掉 PowerShell 再打开一个新的**，执行：

```powershell
flutter doctor -v
```

`Visual Studio - develop Windows apps` 一项应该是绿色的勾。Android、Chrome 相关的项打叉不影响 Windows 编译。

### 9. 编译隐私模式需要的 WindowInjection.dll

Windows 10 2004 及以后的隐私模式（被控时让对方电脑黑屏）要用到 `WindowInjection.dll`，它不在仓库里，云端编译时也是单独编出来的。缺了它，在 Windows 被控端开隐私模式会直接失败。用 RustDesk 官方的源码、固定在和云端相同的版本编一次：

```powershell
git clone https://github.com/rustdesk-org/RustDeskTempTopMostWindow C:\RustDeskTempTopMostWindow; cd C:\RustDeskTempTopMostWindow; git checkout ecd8d6a139eee76845ea66423fb739af450fda90
```

```powershell
$msbuild = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -find "MSBuild\**\Bin\MSBuild.exe" | Select-Object -First 1; & $msbuild WindowInjection\WindowInjection.vcxproj -p:Configuration=Release -p:Platform=x64 /p:TargetVersion=Windows10; cd C:\aliezdesk-build
```

成功后文件在 `C:\RustDeskTempTopMostWindow\WindowInjection\x64\Release\WindowInjection.dll`，以后每次编译都复制它，不用重编。

---

## 二、每次编译

打开一个新的 PowerShell 窗口，**第 1–8 步都在这同一个窗口里做完**。第 1 步设置的服务器地址只对当前窗口有效，中途换窗口，编出来的客户端连的就是错误的地址。

### 1. （可选）内置自己的服务器

**默认跳过这一步**，编出来的是通用客户端：不内置服务器，使用者在设置里自己填 ID 服务器和公钥，或者用 Tailscale 等组网后的 IP 直接连接。

只有给自己用、想把服务器锁死在客户端里时才设置，把 `你的域名` 和 `你的公钥` 换成自己服务器的地址（不带端口）和公钥（`id_ed25519.pub` 的内容），**两项都要设**。这样编出的安装包不要公开发布。

```powershell
$env:ALIEZ_RENDEZVOUS_SERVER = "你的域名"
$env:ALIEZ_RS_PUB_KEY = "你的公钥"
```

### 2. 更新到最新代码，恢复干净状态

```powershell
cd C:\aliezdesk-build; git fetch origin; git reset --hard origin/main; git clean -fd -e target
```

这条命令会：
- 丢弃这个目录里上一次编译留下的所有改动，并更新到最新代码。
- 保留 `target` 目录（Rust 编译缓存），下次编译更快。

### 3. 在 WSL 里生成接口代码

打开开始菜单里的 **Ubuntu 22.04**，按 [安卓版文档](BUILD-android-local.md) 第二部分的 **第 3 步“生成接口代码”** 执行，但**跳过那一步的最后一条命令**（复制到安卓目录的那条），改成执行下面这条，把文件复制到 Windows 的编译目录：

```bash
cd ~/aliezdesk-bridge && for f in src/bridge_generated.rs src/bridge_generated.io.rs flutter/lib/generated_bridge.dart flutter/lib/generated_bridge.freezed.dart; do [ -f "$f" ] && cp "$f" "/mnt/c/aliezdesk-build/$f"; done; echo done
```

这一步的代码块是在 Ubuntu 窗口里执行的。做完回到 PowerShell 窗口继续。

两边必须是同一份代码：第 2 步和第 3 步之间不要往仓库推新的提交。

### 4. 获取 Flutter 依赖

```powershell
cd C:\aliezdesk-build\flutter; flutter pub get --enforce-lockfile; cd ..
```

### 5. 安装 C/C++ 依赖库

第一次要编译 ffmpeg、aom 等库，可能要 30–60 分钟。之后再执行时，vcpkg 发现已经编过就会直接跳过。

```powershell
$env:VCPKG_DEFAULT_HOST_TRIPLET = "x64-windows-static"; & "$env:VCPKG_ROOT\vcpkg.exe" install --triplet x64-windows-static --x-install-root="$env:VCPKG_ROOT\installed"
```

### 6. 编译

```powershell
python .\build.py --portable --flutter --skip-portable-pack --hwcodec --vram
```

第一次大约 30–60 分钟。成功后，编出来的程序在 `flutter\build\windows\x64\runner\Release\`。

整理成安装程序需要的样子。安装程序会原样复制这个文件夹，并且要求里面的主程序叫 `AliezDesk.exe`：

```powershell
Remove-Item -Recurse -Force .\rustdesk -ErrorAction SilentlyContinue; Move-Item .\flutter\build\windows\x64\runner\Release .\rustdesk; Rename-Item .\rustdesk\rustdesk.exe AliezDesk.exe
```

放入隐私模式需要的文件（第一部分第 9 步编出来的）：

```powershell
Copy-Item C:\RustDeskTempTopMostWindow\WindowInjection\x64\Release\WindowInjection.dll .\rustdesk\
```

### 7. 打包成单个安装程序

整段复制执行：

```powershell
Get-ChildItem -Recurse -Path .\flutter\build -Filter Runner.res | Select-Object -First 1 | Copy-Item -Destination .\libs\portable\Runner.res
(Get-Content .\res\manifest.xml) | Where-Object { $_ -notmatch 'dpiAware' } | Set-Content .\res\manifest.xml
cd .\libs\portable
python -m pip install --only-binary=:all: --require-hashes -r ..\..\.github\requirements\portable-pack.txt
python .\generate.py -f ..\..\rustdesk\ -o . -e ..\..\rustdesk\AliezDesk.exe
cd ..\..
New-Item -ItemType Directory -Force .\out | Out-Null
Move-Item -Force .\target\release\rustdesk-portable-packer.exe .\out\aliezdesk-1.5.5-x86_64.exe
```

成功后安装程序在：

```
C:\aliezdesk-build\out\aliezdesk-1.5.5-x86_64.exe
```

### 8. 安装

1. 先退出正在运行的 AliezDesk：右下角托盘图标 → 右键 → 退出。
2. 双击 `C:\aliezdesk-build\out\aliezdesk-1.5.5-x86_64.exe`，选择“安装”，覆盖原来的安装即可，设置不会丢。

只想先试运行、不安装的话，可以直接双击 `C:\aliezdesk-build\rustdesk\AliezDesk.exe`。

---

## 三、常见问题

| 现象 | 原因和处理 |
|---|---|
| `winget`、`git`、`gh`、`flutter` 等提示“无法识别” | 安装后没有重开 PowerShell。关掉再打开一个新的 |
| `python` 打开了微软商店 | Python 没装上，或被系统的“应用执行别名”拦截。在 **设置 → 应用 → 高级应用设置 → 应用执行别名** 里关掉两个 `python` 别名，再重新执行第一部分第 2 步 |
| 编译时提示找不到 `libclang.dll` | 第一部分第 3 步的 `LIBCLANG_PATH` 没设，或 LLVM 装在了别的位置 |
| 报找不到 `bridge_generated.rs` 或 `generated_bridge.dart` | 第二部分第 3 步没做，或复制命令里的路径不对 |
| 编译时报一大堆 Dart 接口相关的错误 | 接口代码和 Windows 编译目录不是同一份代码。重新做第 2 步和第 3 步 |
| `flutter pub get --enforce-lockfile` 失败 | Flutter 版本不是 3.24.5，用 `flutter --version` 检查 |
| vcpkg 下载失败或超时 | 网络问题，换个网络或开代理后重新执行同一条命令，已经编好的库不会重编 |
| 编译时报 `link.exe` 或 `MSVC` 找不到 | Visual Studio 的“使用 C++ 的桌面开发”没装上。打开 Visual Studio Installer → 修改 → 勾选它 |
| 杀毒软件报毒或删文件 | 自己编译的程序没有数字签名，容易被误报。把 `C:\aliezdesk-build` 加入 Windows 安全中心的排除项 |
| 安装时提示“找不到 ...\AliezDesk.exe” | 第 6 步最后那条改名命令没执行 |
| 编出来的程序底部一直“未就绪” | 通用客户端没填服务器时就是这样，不影响用 IP 直接连接。要用 ID 连接，在设置 → 网络里填自己的 ID 服务器和公钥 |

编译出错时，把终端里**最后 30 行左右**的输出截图发给 Claude 排查。
