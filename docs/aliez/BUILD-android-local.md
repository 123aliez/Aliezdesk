# 在自己的电脑上编译 AliezDesk 安卓版（Ubuntu / WSL）

这份文档把 GitHub 上的安卓编译流程（`.github/workflows/aliez-build.yml` 里的 `generate-bridge` 和 `android` 两个任务）搬到本机，所用软件的版本和云端完全一致。本机编译不消耗 GitHub Actions 额度。

**适用环境**：x86_64 的 Ubuntu 22.04 或 24.04。云端就是在 Ubuntu 上编译的，脚本也只适配 Linux，所以不建议在 Mac 上编译安卓版。

- **Windows 电脑**：用 WSL 装一个 Ubuntu 就行。WSL 是 Windows 自带的 Linux 子系统，可以在 Windows 里直接运行 Ubuntu。安装方法见下面的第 0 步。
- **Windows 版也要用到这里的 Ubuntu**：[Windows 版编译文档](BUILD-windows-local.md)里的“接口代码”要在 Ubuntu 里生成，用的就是本文的第一部分和第二部分第 3 步。

| 项目 | 说明 |
|---|---|
| 需要的空间 | 建议空出 60 GB：安卓 SDK/NDK 约 8 GB，两套 Flutter 约 5 GB，vcpkg 依赖 5–10 GB，Rust 编译缓存 10–20 GB |
| 第一次耗时 | 1–2 小时，大部分是自动下载和编译依赖库 |
| 之后再编 | 只改了代码时，一般 15–25 分钟 |

下面所有命令都在 Ubuntu 的终端里执行。每个代码块单独复制、执行，等它结束再执行下一个。

---

## 一、一次性准备（只需要做一次）

### 0. （仅 Windows）安装 WSL 和 Ubuntu

用**管理员身份**打开 PowerShell（开始菜单右键 → 终端（管理员）），执行：

```powershell
wsl --install -d Ubuntu-22.04
```

装完按提示重启电脑。重启后会自动弹出 Ubuntu 窗口，让你设置一个用户名和密码（这个密码以后 `sudo` 时要输入）。以后在开始菜单里打开 **Ubuntu 22.04** 就能进入。

**代码一定要放在 Ubuntu 自己的目录里**（`~` 开头的路径），不要放在 `/mnt/c/...`（Windows 的 C 盘）下。在 C 盘下编译会慢好几倍。

### 1. 安装系统依赖

```bash
sudo apt-get update && sudo apt-get install -y clang cmake curl gcc git g++ gcc-multilib g++-multilib libc6-dev libclang-dev libgtk-3-dev llvm-dev nasm ninja-build openjdk-17-jdk-headless pkg-config wget unzip xz-utils zip libglu1-mesa
```

### 2. 安装 GitHub 命令行工具并下载代码

仓库是私有的，用 GitHub 官方命令行工具 `gh` 登录后克隆：

```bash
sudo apt-get install -y gh || (sudo snap install gh)
```

```bash
gh auth login
```

按提示选 GitHub.com → HTTPS → 用浏览器登录。

然后克隆两份代码：

```bash
gh repo clone 123aliez/aliezdesk ~/aliezdesk-bridge && gh repo clone 123aliez/aliezdesk ~/aliezdesk-android
```

- `~/aliezdesk-bridge`：专门用来生成接口代码。生成时要改 Flutter 依赖版本，所以和编译目录分开。
- `~/aliezdesk-android`：用来编译安卓版。只编 Windows 版的话，这一份可以不要。

### 3. 安装 Rust 1.75

Rust 是 AliezDesk 核心部分用的编程语言。云端的安卓编译和接口代码生成都用 1.75 版：

```bash
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain 1.75 --component rustfmt
```

```bash
source "$HOME/.cargo/env" && rustup target add aarch64-linux-android
```

### 4. 安装接口代码生成工具和 cargo-ndk

- **接口代码**（bridge）：Rust 核心和 Flutter 界面之间互相调用的“翻译层”代码。它不在仓库里，每次编译前都要用工具重新生成。
- **cargo-ndk**：把 Rust 代码编译成安卓可用的库的辅助工具。

三个工具都固定版本，和云端一致：

```bash
cargo install cargo-expand --version 1.0.95 --locked
```

```bash
cargo install flutter_rust_bridge_codegen --version 1.80.1 --features "uuid" --locked
```

```bash
cargo install cargo-ndk --version 3.1.2 --locked
```

### 5. 安装两套 Flutter

Flutter 是 AliezDesk 界面用的框架。云端用两个版本：

- **3.22.3**：只用来生成接口代码。
- **3.24.5**：用来编译安卓版和 Windows 版。

```bash
git clone --depth 1 -b 3.22.3 https://github.com/flutter/flutter.git ~/flutter-3.22.3
```

```bash
git clone --depth 1 -b 3.24.5 https://github.com/flutter/flutter.git ~/flutter-3.24.5
```

给 3.24.5 打一个下拉菜单的补丁（云端也打了这个补丁）：

```bash
git -C ~/flutter-3.24.5 apply ~/aliezdesk-bridge/.github/patches/flutter_3.24.4_dropdown_menu_enableFilter.diff
```

把 3.24.5 设为默认：

```bash
echo 'export PATH="$HOME/flutter-3.24.5/bin:$PATH"' >> ~/.bashrc && source ~/.bashrc && flutter --version
```

第一次执行 `flutter` 会自动下载 Dart，等它结束，最后应显示 `Flutter 3.24.5`。

### 6. 安装 vcpkg

vcpkg 是 C/C++ 库管理工具，用来编译 opus、libvpx、aom 等音视频库。要固定在和云端相同的版本：

```bash
git clone https://github.com/microsoft/vcpkg.git ~/vcpkg && cd ~/vcpkg && git checkout 9e593bb18ea69cc5095e012465dcd675a822ed0d && ./bootstrap-vcpkg.sh -disableMetrics && cd ~
```

```bash
echo 'export VCPKG_ROOT="$HOME/vcpkg"' >> ~/.bashrc && source ~/.bashrc
```

> **只编 Windows 版的话，做到这里就可以了**，回到 [Windows 版文档](BUILD-windows-local.md)继续。下面第 7–9 步只有安卓版需要。

### 7. 安装安卓 SDK

安卓 SDK 是 Google 提供的安卓开发工具包，里面有编译 apk 要用的平台文件和签名工具。下载 Google 的命令行工具包：

```bash
mkdir -p ~/android-sdk/cmdline-tools && cd ~/android-sdk/cmdline-tools && wget https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip && unzip -q commandlinetools-linux-11076708_latest.zip && mv cmdline-tools latest && rm commandlinetools-linux-11076708_latest.zip && cd ~
```

```bash
echo 'export ANDROID_HOME="$HOME/android-sdk"' >> ~/.bashrc && echo 'export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"' >> ~/.bashrc && source ~/.bashrc
```

安装需要的组件。中途会问是否接受许可协议，一路输入 `y`：

```bash
sdkmanager --licenses && sdkmanager "platform-tools" "platforms;android-36" "build-tools;36.0.0"
```

```bash
flutter config --android-sdk "$ANDROID_HOME"
```

### 8. 安装安卓 NDK r28c

NDK 是用来把 C/C++/Rust 代码编译成安卓库的工具包，版本要和云端一致：

```bash
cd ~ && wget https://dl.google.com/android/repository/android-ndk-r28c-linux.zip && unzip -q android-ndk-r28c-linux.zip && rm android-ndk-r28c-linux.zip
```

```bash
echo 'export ANDROID_NDK_HOME="$HOME/android-ndk-r28c"' >> ~/.bashrc && echo 'export ANDROID_NDK_ROOT="$HOME/android-ndk-r28c"' >> ~/.bashrc && source ~/.bashrc
```

### 9. 放好安卓签名密钥

安卓的每个安装包都要用密钥签名。**必须用原来那个 `aliezdesk-release.jks`**，否则新包无法覆盖安装旧版。

1. 把 `aliezdesk-release.jks` 复制到 Ubuntu 里，例如放到 `~/aliezdesk-keys/`。
   - WSL 里可以这样从 Windows 复制（把路径换成文件实际所在位置）：
     ```bash
     mkdir -p ~/aliezdesk-keys && cp "/mnt/c/Users/你的Windows用户名/Desktop/aliezdesk-release.jks" ~/aliezdesk-keys/
     ```
2. 打开 `github-secrets.txt`，找到下面三项：
   - `ANDROID_ALIAS`
   - `ANDROID_KEY_STORE_PASSWORD`
   - `ANDROID_KEY_PASSWORD`
3. 创建签名配置文件：

   ```bash
   nano ~/aliezdesk-android/flutter/android/key.properties
   ```

   填入下面四行，把尖括号部分换成实际值，`你的用户名` 换成 Ubuntu 用户名：

   ```
   storeFile=/home/你的用户名/aliezdesk-keys/aliezdesk-release.jks
   keyAlias=<ANDROID_ALIAS 的值>
   storePassword=<ANDROID_KEY_STORE_PASSWORD 的值>
   keyPassword=<ANDROID_KEY_PASSWORD 的值>
   ```

   按 `Ctrl+O` 回车保存，再按 `Ctrl+X` 退出。

这个文件被 git 忽略，不会被提交，下面每次编译时的“恢复干净状态”也不会删掉它，只需要做一次。

---

## 二、每次编译（安卓版）

打开一个新的 Ubuntu 终端，**第 1–7 步都在这同一个窗口里做完**。第 1 步设置的服务器地址只对当前窗口有效，中途换窗口，编出来的客户端连的就是错误的地址。

### 1. （可选）内置自己的服务器

**默认跳过这一步**，编出来的是通用客户端：不内置服务器，使用者在设置里自己填 ID 服务器和公钥，或者用 Tailscale 等组网后的 IP 直接连接。

只有给自己用、想把服务器锁死在客户端里时才设置，把 `你的域名` 和 `你的公钥` 换成自己服务器的地址（不带端口）和公钥（`id_ed25519.pub` 的内容），**两项都要设**。这样编出的安装包不要公开发布。

```bash
export ALIEZ_RENDEZVOUS_SERVER="你的域名"
export ALIEZ_RS_PUB_KEY="你的公钥"
```

### 2. 更新到最新代码，恢复干净状态

```bash
cd ~/aliezdesk-android && git fetch origin && git reset --hard origin/main && git clean -fd -e target
```

这条命令会：
- 丢弃这个目录里上一次编译留下的所有改动，并更新到最新代码。
- 保留 `target` 目录（Rust 编译缓存），下次编译更快。
- 保留 `key.properties`。

### 3. 生成接口代码

这一步在 `~/aliezdesk-bridge` 里用 Flutter 3.22.3 生成接口代码，和云端的 `generate-bridge` 任务完全一样。**Windows 版也用这一步。**

先把这个目录更新到最新代码，并按云端的做法降一个依赖版本：

```bash
cd ~/aliezdesk-bridge && git fetch origin && git reset --hard origin/main && git clean -fd -e target
```

```bash
sed -i -e 's/extended_text: 14.0.0/extended_text: 13.0.0/g' flutter/pubspec.yaml && git apply .github/patches/flutter_3.22_bridge_pubspec.lock.diff
```

```bash
cd flutter && ~/flutter-3.22.3/bin/flutter pub get --enforce-lockfile && cd ..
```

然后生成接口代码：

```bash
PATH="$HOME/flutter-3.22.3/bin:$PATH" flutter_rust_bridge_codegen --rust-input ./src/flutter_ffi.rs --dart-output ./flutter/lib/generated_bridge.dart --c-output ./flutter/macos/Runner/bridge_generated.h
```

最后把生成的文件复制到安卓编译目录：

```bash
for f in src/bridge_generated.rs src/bridge_generated.io.rs flutter/lib/generated_bridge.dart flutter/lib/generated_bridge.freezed.dart; do [ -f "$f" ] && cp "$f" ~/aliezdesk-android/"$f"; done; cd ~/aliezdesk-android
```

### 4. 获取 Flutter 依赖

```bash
cd ~/aliezdesk-android/flutter && flutter pub get --enforce-lockfile && cd ..
```

### 5. 安装 C/C++ 依赖库

第一次要编译 ffmpeg、aom 等库，可能要 30–60 分钟。之后再执行时，vcpkg 发现已经编过就会直接跳过。

```bash
./flutter/build_android_deps.sh arm64-v8a
```

### 6. 编译 Rust 核心库

```bash
./flutter/ndk_arm64.sh
```

第一次大约 15–30 分钟。

### 7. 打包并签名 apk

把上一步编出来的库放进安卓工程，再调大 Gradle（安卓的打包工具）的内存上限。整段复制执行：

```bash
sed -i "s/org.gradle.jvmargs=-Xmx1024M/org.gradle.jvmargs=-Xmx2g/g" ./flutter/android/gradle.properties
jni=./flutter/android/app/src/main/jniLibs/arm64-v8a
mkdir -p "$jni"
cp "$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so" "$jni/"
cp ./target/aarch64-linux-android/release/liblibrustdesk.so "$jni/librustdesk.so"
```

打包。签名会按 `key.properties` 自动完成：

```bash
cd flutter && flutter build apk --release --target-platform android-arm64 --split-per-abi && cd ..
```

成功后安装包在：

```
~/aliezdesk-android/flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

检查签名是否用的是你的密钥：

```bash
"$ANDROID_HOME/build-tools/36.0.0/apksigner" verify --print-certs ./flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

输出里的 `Signer #1 certificate DN` 应该是你的密钥信息，不能是 `CN=Android Debug`。

### 8. 拷到手机安装

WSL 里可以直接复制到 Windows 的“下载”文件夹，再用数据线或聊天工具传到手机：

```bash
cp ./flutter/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk "/mnt/c/Users/你的Windows用户名/Downloads/aliezdesk-1.5.4-aarch64.apk"
```

在手机上打开这个 apk 安装。签名相同，会直接覆盖旧版，设置不会丢。

---

## 三、常见问题

| 现象 | 原因和处理 |
|---|---|
| `cargo: command not found` 或 `flutter_rust_bridge_codegen: command not found` | 执行 `source "$HOME/.cargo/env"` |
| 生成接口代码时提示找不到 `libclang` | 第一部分第 1 步的 `libclang-dev llvm-dev` 没装上，重新执行那条命令 |
| `git apply` 报 `patch does not apply` | 第二部分第 3 步前面那条 `git reset --hard` 没执行，补丁被打了两次 |
| `flutter pub get --enforce-lockfile` 失败 | Flutter 版本不对，用 `flutter --version` 检查。生成接口代码要用 3.22.3，编译要用 3.24.5 |
| `ANDROID_NDK_HOME` 未设置 | 执行 `source ~/.bashrc`，或检查第一部分第 8 步 |
| vcpkg 下载失败或超时 | 网络问题，换个网络或开代理后重新执行同一条命令，已经编好的库不会重编 |
| 编译时内存不足、WSL 被关掉 | WSL 默认最多只用电脑一半的内存。在 Windows 的 `C:\Users\你的用户名\.wslconfig` 里写入 `[wsl2]` 和 `memory=12GB` 两行，在 PowerShell 执行 `wsl --shutdown` 后重新打开 Ubuntu |
| 手机提示“与已安装的应用签名不一致” | `key.properties` 没生效，用了调试密钥。按第一部分第 9 步检查路径和密码 |
| 编出来的程序底部一直“未就绪” | 通用客户端没填服务器时就是这样，不影响用 IP 直接连接。要用 ID 连接，在设置 → 网络里填自己的 ID 服务器和公钥 |

编译出错时，把终端里**最后 30 行左右**的输出截图发给 Claude 排查。
