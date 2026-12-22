# 在自己的 Mac 上编译 AliezDesk（Apple Silicon）

这份文档把 GitHub 上的 Mac 编译流程（`.github/workflows/aliez-build.yml` 里的 `generate-bridge` 和 `mac` 两个任务）搬到本机，版本号与云端完全一致。本机编译不消耗 GitHub Actions 额度。

适用：M 系列芯片的 Mac（例如 M4 Mac mini），macOS 14 或更新。

已经编译好的 Apple Silicon 安装包、SHA-256 校验值和构建记录见 [releases/macos](../../releases/macos/README.md)。

| 项目 | 说明 |
|---|---|
| 需要的空间 | 建议空出 80 GB。Xcode 约 15–20 GB，Rust 编译缓存 10–20 GB，vcpkg 依赖 5–10 GB，Flutter 约 3 GB |
| 第一次耗时 | 1–2 小时，大部分是自动下载和编译依赖库 |
| 之后再编 | 只改了代码时，一般十几分钟 |

下面所有命令都在"终端"里执行。每个代码块单独复制、执行，等它结束再执行下一个。

---

## 一、一次性准备（只需要做一次）

### 1. 安装 Xcode

在 App Store 搜索 **Xcode** 安装（必须是完整的 Xcode，只装"命令行工具"不够）。装好后打开一次 Xcode，同意许可协议，等它装完附加组件；询问要下载哪些平台时，**只选 macOS**，iOS 等模拟器都不用装。

然后在终端执行：

```bash
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
```

```bash
sudo xcodebuild -license accept
```

### 2. 安装 Homebrew

Homebrew 是 Mac 上的软件包管理器，后面的工具都用它装。已经装过可以跳过。

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

装完后按它最后的提示，把 Homebrew 加入 PATH（通常是下面这两行）：

```bash
echo 'eval "$(/opt/homebrew/bin/brew shellenv)"' >> ~/.zprofile
```

```bash
eval "$(/opt/homebrew/bin/brew shellenv)"
```

### 3. 安装编译工具

```bash
brew install llvm create-dmg gnu-sed pkg-config cmake ninja nasm cocoapods gh
```

### 4. 安装 Rust 1.81

```bash
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain 1.81
```

```bash
source "$HOME/.cargo/env"
```

```bash
rustup component add rustfmt
```

### 5. 安装 Flutter 3.44.9

```bash
git clone --depth 1 --branch 3.44.9 https://github.com/flutter/flutter.git ~/flutter-3.44.9
```

```bash
echo 'export PATH="$HOME/flutter-3.44.9/bin:$PATH"' >> ~/.zprofile && export PATH="$HOME/flutter-3.44.9/bin:$PATH"
```

```bash
flutter --version
```

最后一条第一次运行会下载 Flutter 引擎，几分钟后显示 `Flutter 3.44.9` 即可。

然后做两处和云端一致的设置：

```bash
flutter config --no-enable-swift-package-manager
```

```bash
cd "$(dirname "$(which flutter)")" && gsed -i -e 's/_setFramesEnabledState(false);/\/\/_setFramesEnabledState(false);/g' ../packages/flutter/lib/src/scheduler/binding.dart && cd ~
```

第二条是绕过 Flutter 的一个已知问题（flutter/flutter#133533），和云端编译做的修改一样。

### 6. 安装接口代码生成工具

Rust 和 Flutter 之间的接口代码（bridge）不在仓库里，每次编译前要生成。先装两个固定版本的生成工具：

```bash
cargo install cargo-expand --version 1.0.95 --locked
```

```bash
cargo install flutter_rust_bridge_codegen --version 1.80.1 --features "uuid" --locked
```

如果第二条用 Rust 1.81 编译失败，改用云端生成接口代码时用的 Rust 1.75：

```bash
rustup toolchain install 1.75 && cargo +1.75 install flutter_rust_bridge_codegen --version 1.80.1 --features "uuid" --locked
```

### 7. 安装 vcpkg

vcpkg 是 C/C++ 库管理工具，用来编译 opus、libvpx、aom、ffmpeg 等音视频库。要固定在和云端相同的版本：

```bash
git clone https://github.com/microsoft/vcpkg.git ~/vcpkg && cd ~/vcpkg && git checkout 9e593bb18ea69cc5095e012465dcd675a822ed0d && ./bootstrap-vcpkg.sh -disableMetrics && cd ~
```

```bash
echo 'export VCPKG_ROOT="$HOME/vcpkg"' >> ~/.zprofile && export VCPKG_ROOT="$HOME/vcpkg"
```

### 8. 下载仓库代码

仓库是私有的，先登录 GitHub（按提示在浏览器里授权）：

```bash
gh auth login
```

单独克隆一份专门用于编译的代码。编译过程会自动改动一些文件（见第二部分），放在单独的目录里不会和你平时改代码的目录混在一起：

```bash
gh repo clone 123aliez/aliezdesk ~/aliezdesk-build
```

---

## 二、每次编译

每次编译都从这里开始。打开一个新的终端窗口，**第 1–8 步都在这同一个窗口里做完**：前面设置的服务器地址和 GNU sed 只对当前窗口有效，中途换窗口会导致编出来的地址不对，或者第 6 步的 sed 命令出错。

### 1. （可选）内置自己的服务器

**默认跳过这一步**，编出来的是通用客户端：不内置服务器，使用者在设置里自己填 ID 服务器和公钥，或者用 Tailscale 等组网后的 IP 直接连接。

只有给自己用、想把服务器锁死在客户端里时才设置，把 `你的域名` 和 `你的公钥` 换成自己服务器的地址（不带端口）和公钥（`id_ed25519.pub` 的内容），**两项都要设**。这样编出的安装包不要公开发布。

```bash
export ALIEZ_RENDEZVOUS_SERVER="你的域名"
export ALIEZ_RS_PUB_KEY="你的公钥"
```

### 2. 更新到最新代码，恢复干净状态

```bash
cd ~/aliezdesk-build && git fetch origin && git reset --hard origin/main && git clean -fd -e target
```

这会丢弃这个编译目录里上一次编译留下的所有改动，并更新到最新代码。`target` 目录（Rust 编译缓存）会保留，下次编译更快。

### 3. 应用 Flutter 3.44 的源码补丁

Mac 版用 Flutter 3.44.9 编译，需要先对部分源码打补丁。补丁脚本只认 GNU sed，所以先把 gnu-sed 放到最前面：

```bash
export PATH="$(brew --prefix gnu-sed)/libexec/gnubin:$PATH"
```

```bash
bash .github/patches/apply_flutter_3.44_source_patches.sh
```

```bash
cd flutter && flutter pub get --enforce-lockfile && cd ..
```

### 4. 生成接口代码

```bash
flutter_rust_bridge_codegen --rust-input ./src/flutter_ffi.rs --dart-output ./flutter/lib/generated_bridge.dart --c-output ./flutter/macos/Runner/bridge_generated.h --llvm-path "$(brew --prefix llvm)"
```

```bash
cp ./flutter/macos/Runner/bridge_generated.h ./flutter/ios/Runner/bridge_generated.h
```

成功后会生成 `src/bridge_generated.rs`、`flutter/lib/generated_bridge.dart` 等文件。

### 5. 安装 C/C++ 依赖库

第一次要编译 ffmpeg、aom 等库，可能要 30–60 分钟；之后再执行，vcpkg 发现已经编过就会直接跳过。

```bash
"$VCPKG_ROOT/vcpkg" install --x-install-root="$VCPKG_ROOT/installed"
```

如果失败，最后几行会提示是哪个库出错；把终端里的错误截图发给 Claude。

### 6. 设置最低系统版本为 macOS 12.3

和云端一致（屏幕采集用的 ScreenCaptureKit 需要 12.3 以上）：

```bash
MIN_MACOS_VERSION="12.3"
sed -i -e "s/MACOSX_DEPLOYMENT_TARGET\=[0-9]*.[0-9]*/MACOSX_DEPLOYMENT_TARGET=${MIN_MACOS_VERSION}/" build.py
sed -i -e "s/platform :osx, '.*'/platform :osx, '${MIN_MACOS_VERSION}'/" flutter/macos/Podfile
sed -i -e "s/osx_minimum_system_version = \"[0-9]*.[0-9]*\"/osx_minimum_system_version = \"${MIN_MACOS_VERSION}\"/" Cargo.toml
sed -i -e "s/MACOSX_DEPLOYMENT_TARGET = [0-9]*.[0-9]*;/MACOSX_DEPLOYMENT_TARGET = ${MIN_MACOS_VERSION};/" flutter/macos/Runner.xcodeproj/project.pbxproj
export MACOSX_DEPLOYMENT_TARGET=${MIN_MACOS_VERSION}
```

这一块可以整段复制，一起执行。

Podfile 的 `post_install` 会把各插件低于应用最低版本的 deployment target 同步提升（保留插件原本更高的要求）。这样 Xcode 27 不会再因旧插件仍声明 macOS 10.x 而拒绝构建；修改最低版本后，下次 `flutter build macos` 会通过 CocoaPods 重新生成设置。

### 7. 编译

```bash
./build.py --flutter --hwcodec --unix-file-copy-paste --screencapturekit
```

第一次大约 20–40 分钟。成功后程序在：

```
~/aliezdesk-build/flutter/build/macos/Build/Products/Release/AliezDesk.app
```

### 8. 签名

没有苹果开发者账号，用"临时签名"（ad-hoc）。整段复制执行：

```bash
app=./flutter/build/macos/Build/Products/Release/AliezDesk.app
find "$app/Contents/Frameworks" -type f -print0 | while IFS= read -r -d '' f; do
  if file -b "$f" | grep -q 'Mach-O'; then codesign --force --sign - "$f"; fi
done
find "$app/Contents/Frameworks" -depth -type d -name '*.framework' -print0 | \
  xargs -0 -I{} codesign --force --sign - {}
codesign --force --sign - "$app/Contents/MacOS/service"
codesign --force --sign - --entitlements ./flutter/macos/Runner/Release.entitlements "$app"
codesign --verify --deep --strict --verbose=2 "$app"
```

最后一行输出 `valid on disk` 和 `satisfies its Designated Requirement` 就说明签名成功。

### 9. 安装到本机

只给这台 Mac 自己用的话，不用打包 dmg，直接替换：

1. 先退出正在运行的 AliezDesk（菜单栏图标 → 退出）。
2. 执行：

```bash
rm -rf /Applications/AliezDesk.app && cp -R ./flutter/build/macos/Build/Products/Release/AliezDesk.app /Applications/
```

3. 打开"应用程序"里的 AliezDesk。签名变了，所以要到 **系统设置 → 隐私与安全性**，在"屏幕录制"和"辅助功能"里**先删除 AliezDesk，再重新添加并打开**。
4. 回到 AliezDesk，点底部的"启动服务"，按提示输入电脑密码。
5. 被远程连接时，AliezDesk 会把 Mac 的声音传给对方，同时让 Mac 本机不出声（需要 macOS 14.2 或更新）。第一次有人连接时，系统可能会询问是否允许 AliezDesk“录制系统音频”，要允许。没有弹窗、对方又听不到声音的话，到 **系统设置 → 隐私与安全性 → 屏幕与系统录音**，在“仅系统录音”一栏里添加并打开 AliezDesk，然后停止服务再启动一次。

### 10. （可选）打包 dmg

要拷给另一台 Mac 安装时才需要：

```bash
create-dmg --icon "AliezDesk.app" 200 190 --hide-extension "AliezDesk.app" --window-size 800 400 --app-drop-link 600 185 aliezdesk-1.5.5-aarch64.dmg ./flutter/build/macos/Build/Products/Release/AliezDesk.app
```

生成的 `aliezdesk-1.5.5-aarch64.dmg` 在 `~/aliezdesk-build/` 下。在另一台 Mac 上安装后，要执行一次 `xattr -cr /Applications/AliezDesk.app` 才能打开。

---

## 三、常见问题

| 现象 | 原因和处理 |
|---|---|
| `flutter_rust_bridge_codegen: command not found` | `~/.cargo/bin` 不在 PATH 里，执行 `source "$HOME/.cargo/env"` |
| 生成接口代码时提示找不到 `libclang` | 没带 `--llvm-path` 参数，或者 `brew install llvm` 没装成功 |
| 补丁脚本报 `sed: 1: ... invalid command` | 没执行第二部分第 3 步的 `export PATH=...gnubin...`，用到了 macOS 自带的 sed |
| `flutter pub get --enforce-lockfile` 失败 | Flutter 版本不是 3.44.9，用 `flutter --version` 检查 |
| vcpkg 下载失败或超时 | 网络问题，换个网络或开代理后重新执行同一条命令，已经编好的库不会重编 |
| `pod install` 相关报错 | 执行 `brew reinstall cocoapods` 后重新编译 |
| 编出来的程序底部一直“未就绪” | 通用客户端没填服务器时就是这样，不影响用 IP 直接连接。要用 ID 连接，在设置 → 网络里填自己的 ID 服务器和公钥 |
| 打开程序后能看到画面但无法控制 | 签名变了，"辅助功能"授权失效，按第 9 步重新授权 |

编译出错时，把终端里**最后 30 行左右**的输出截图发给 Claude 排查。
