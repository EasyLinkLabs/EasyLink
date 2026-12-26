# Flutter 接入通信核心

以下步骤用于开发和构建验证。未接入原生库时，Flutter 界面仍可构建，通信功能不可用。加载库时不会自动开始发现或传输。请只使用自己编译且与 Dart 接口匹配的库。

如果只需要测试包，请查看 [官网下载页面](https://easylinklabs.github.io/EasyLink-Web/)。以下命令面向本地开发。

## 准备两个同级仓库
在 [build.yml](.github/workflows/build.yml) 读取 `CORE_REV`、`FLUTTER_VERSION` 和 `RUST_VERSION`，将 [EasyLink-Core](https://github.com/EasyLinkLabs/EasyLink-Core) 切换到对应提交，安装相同的 Flutter 版本。Apple 工作流复用客户端指定的 Core 提交和 Flutter 版本。

```text
同一目录/
  EasyLink/
    app/
    tool/build_core.py
  EasyLink-Core/
    Cargo.toml
    prepare.sh
```

本次开发基线使用 Flutter 3.50.4（内含 Dart 3.14.4）、Rust 1.101.0、Python 3.15.3 和 Git。升级时选上游正式版，验证后固定具体版本，让本地调试与 GitHub 构建使用同一套工具。Flutter 插件和 Rust 依赖按项目锁文件解析。

如本机默认 Rust 不同，可在当前终端运行 `rustup toolchain install 1.101.0 --profile minimal`，再执行 `export RUSTUP_TOOLCHAIN=1.101.0`（PowerShell 使用 `$env:RUSTUP_TOOLCHAIN = '1.101.0'`）。无需更改其他项目的默认版本。

先在 `EasyLink-Core` 根目录运行 `sh prepare.sh`，Windows 可用 Git Bash。该脚本需要联网获取固定版本的 LocalSend 源码。再回到 `EasyLink` 根目录，按下面的平台步骤构建。Windows 可把 `python3` 换成 `py -3`。

### Windows

使用与 Flutter 目标架构一致的 MSVC Rust 工具链和 Visual Studio 的 C++ 桌面开发组件。

```sh
python3 tool/build_core.py windows
cd app
flutter pub get --enforce-lockfile
flutter run --debug -d windows
```

CMake 的 Debug 安装步骤把 `app/windows/native/easylink_core.dll` 复制到可执行文件旁。若系统询问是否允许入站连接，只选择受信任的专用网络。

### Windows 11 x64 摄像头与麦克风构建

上面的普通调试构建适合开发文件和预览功能。完整测试包使用 [build.yml](.github/workflows/build.yml) 中的 `DRIVERS_REV`，将 [EasyLink-Drivers](https://github.com/EasyLinkLabs/EasyLink-Drivers) 检出到上述两个仓库的同级目录。使用 Visual Studio 2026 的 C++ 桌面开发组件、Windows 11 SDK、CMake 4.5.2 和 Inno Setup 7.1.1。独立摄像头组件用 CMake 4.5.2，Flutter Windows 构建使用 Visual Studio 随附的 CMake。GitHub 构建在临时目录中下载并校验 CMake 和 Inno Setup，普通调试无需安装打包工具。使用干净的打包工作区，按工作流顺序执行。

1. 在 `app` 中执行 `flutter pub get --enforce-lockfile`，回到客户端仓库根目录。
2. 构建并测试 `../EasyLink-Drivers/windows/camera`，输出到其 `build/Release`。用 `ISCC.exe /DBuildVersion=0.5.0.1 tool/camera.iss` 生成独立组件安装包。
3. 执行 `python tool/windows_plugin.py`。脚本下载并校验固定的 flutter_webrtc 1.8.0，通过 `--desktop` 生成含视频输出、独立试听与授权麦克风输出的 Windows 插件到 `dist/flutter_webrtc`，通过临时 `app/pubspec_overrides.yaml` 离线解析并检查只有此项依赖变化。不要提交打包工作区的锁文件或将其用于其他平台。
4. 执行 `python tool/build_core.py windows --release`。PowerShell 中设置 `$env:EASYLINK_CAMERA_SETUP_SHA256 = (Get-FileHash dist/EasyLinkCameraSetup.exe -Algorithm SHA256).Hash`，在同一个终端进入 `app` 执行 `flutter build windows --release --no-pub --build-number=1`。
5. 按工作流复制 VC++ 运行库并从客户端仓库根目录运行 `ISCC.exe tool/installer.iss`。不要重新生成已内嵌摘要的组件。打包不会启用系统摄像头。
6. 确认插件具备 `easylinkIsolatedAudio`、`easylinkMonitorAudio`、`easylinkAudioStatus` 和 `easylinkOutput`。构建与安装测试均排除第三方驱动、实验内核驱动和额外安装程序。音频采用 WASAPI，运行时需要已安装并通过[设备检查](https://github.com/EasyLinkLabs/EasyLink-Drivers/blob/main/windows/audio/README.md)的标准版 VB-CABLE。

### macOS 与 iOS 共用准备

需要 Mac、完整的 Xcode 及其命令行工具、CocoaPods 和最新 Rust stable。先在客户端仓库根目录执行以下命令。使用 CocoaPods 解析 Apple 插件，包括 flutter_webrtc 所依赖的 WebRTC-SDK。iPhone 的相机使用说明仅用于扫码，不提供媒体采集功能。

```sh
flutter config --no-enable-swift-package-manager
(cd app && flutter pub get --enforce-lockfile)
```

#### macOS 11 及以上

v0.6 的 Mac 输出插件单独锁定在 [apple.yml](.github/workflows/apple.yml) 的 `MAC_DRIVERS_REV`。将 [EasyLink-Drivers](https://github.com/EasyLinkLabs/EasyLink-Drivers) 放在与本仓库同级的目录，使用对应版本。建议在独立的 Mac 构建副本运行。先完成共用准备，再从本仓库根目录执行下列命令。

```sh
# 校验插件与依赖锁，临时接入独立的视频和音频通路
python3 tool/mac_plugins.py

# 日常调试，只编译当前 Mac 的架构
python3 tool/build_core.py macos
(cd app && flutter run --debug -d macos --no-pub)

# 发布配置验证，合并 Apple Silicon 和 Intel 两个架构的通信库
rustup target add aarch64-apple-darwin x86_64-apple-darwin
python3 tool/build_core.py macos --release
(cd app && flutter build macos --release --no-pub)
```

Debug 使用 `app/macos/native/libeasylink_core.dylib`，Release 使用其 `release/` 子目录下的同名库。Xcode 将库放入应用的 `Contents/Frameworks` 并签名。沙盒仅允许网络收发与读写用户明确选择的文件或目录。首次联网可能弹出本地网络授权。CI 构建使用本地临时签名，未经 Developer ID 签名与公证。

[Mac 适配脚本](tool/mac_plugins.py)将锁定版本的 flutter_webrtc 复制到本机的 `dist/mac_plugins`，通过 `pubspec_overrides.yaml` 接入两项插件。不会修改 pub 缓存。不要把临时依赖锁或注册文件提交到 Git。切回 iPhone 或其他平台前运行 `python3 tool/mac_plugins.py --clean`，再执行共用准备。不要从临时签名产物中提取并手动加载扩展。

Mac 应用的文件与预览功能可在开发构建测试。虚拟摄像头和麦克风需要 macOS 13 及以上。临时签名应用不能激活扩展或写入系统设备。开发者须使用同一团队的身份签署主应用、相机扩展和 HAL，完成公证后才能分发，见[签名和打包](SIGNING.md)。仅使用 iPhone 和 Mac 进行通话可优先用[连续互通相机](https://support.apple.com/zh-cn/102546)。

#### iOS 13 及以上

真机和模拟器分别编译静态库，不能混用。脚本在 `app/ios/native/<配置>/<SDK>/` 创建库和 Xcode 配置，链接时强制保留 FFI 入口。Dart 通过 `DynamicLibrary.process()` 查找主程序中的符号。

```sh
# 模拟器，arm64 与 x86_64
rustup target add aarch64-apple-ios-sim x86_64-apple-ios
python3 tool/build_core.py ios-simulator
(cd app && flutter build ios --debug --simulator --no-pub)

# 真机 arm64，先验证无签名 Release 编译
rustup target add aarch64-apple-ios
python3 tool/build_core.py ios --release
(cd app && flutter build ios --release --no-pub --no-codesign)

# 使用 Xcode 运行真机 Debug 前另行生成调试静态库
python3 tool/build_core.py ios
open app/ios/Runner.xcworkspace
```

- **签名**　给 Runner 与 EasyLinkShare 两个 target 选择同一个 Apple 开发团队，并为它们配置同一 App Group `group.io.easylinklabs.easylink`。若换团队需要重新注册标识，须同步更新两个 Bundle ID、`EasyLink.entitlements` 和 `ShareCache.swift`。未签名的真机包不能直接安装。
- **局域网**　用户需允许本地网络访问。苹果客户端在系统的 `NSBonjourServices` 声明 `_easylink._tcp`，通过 Bonjour 查找另一台开启接收的苹果设备。广播已有 HTTPS 服务的端口、名称、图标和公开指纹。iOS 直接使用 LocalSend UDP 组播自动发现仍受 [Apple 组播权限](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.multicast) 限制。默认配置未申请组播权限。在可互访的网络上保持两端应用在前台。手机发出时扫描接收端二维码，电脑发出时可在电脑上点「让手机扫码接收」，由 iPhone 点「扫码收文件」。这两条路径均不要求组播。只有 Apple 批准并更新对应描述文件后，才给 Runner 启用 Multicast Networking。
- **接收与导出**　接收的文件位于应用文档目录的 EasyLink 子目录。可在收件箱里预览、另存为或分享一份临时副本。iOS 14 起可以通过 PHPicker 只导入选中的照片和视频，无需授权整个相册。可在系统「文件 → 我的 iPhone → EasyLink → EasyLink」查看、复制或分享。开启文件共享会让整个 Documents 目录可见，不能在此处保存密钥、身份信息或内部缓存。
- **从系统分享**　在照片或文件中选择普通文件，点「分享 → EasyLink」。扩展把每批最多 100 项、总计不超过 2 GiB 的文件暂存到 App Group 缓存。准备完成后打开 EasyLink，检查文件、选择目标并确认。导入不会自动发送。移除已选项时清理对应缓存，超过一天的遗留批次在后续访问时清理。系统也可能回收缓存。

#### Apple 构建产物

从仓库根目录可用下面的命令分别复查已构建的 Mac Release 应用和 iPhone 真机应用。Mac 输出路径必须尚不存在。iPhone 检查只读取真机包内主应用与分享扩展的标识、平台、版本和可执行文件，无需密钥。

```sh
mkdir -p dist
bash tool/mac_dmg.sh preview app/build/macos/Build/Products/Release/easylink.app dist/EasyLink-macOS.dmg
python3 -B tool/apple_testflight.py check app/build/ios/iphoneos/Runner.app
```

Mac 预览版 DMG 与 ZIP 来自同一临时签名的应用。DMG 含 `EasyLink.app` 和指向 `/Applications` 的快捷方式。脚本核验映像和签名，只读挂载后对比主程序、核心库、签名资源和应用信息。系统阻止打开时请保留保护设置。Developer ID 签名、DMG 公证与 TestFlight 本地导出见[平台分发步骤](SIGNING.md)。

[苹果开发版发布工作流](.github/workflows/apple-preview.yml)只接受本仓库 main 分支成功的 Apple 构建，以及指向同一提交的开发预发布草稿。维护者为对应版本准备草稿（例如 `apple-v0.8.0-dev.1`），在 main 手动运行并填写构建 ID 和标签。工作流核对来源和摘要，将 iPhone 真机包重排为未签名 IPA，复核上传后的三份下载文件和 `SHA256SUMS.txt`，再公开为预发布。它不会替换 Android 和 Windows 用户使用的 Latest。

[Apple build checks](.github/workflows/apple.yml) 独立验证 macOS、iOS 真机和模拟器。工作流检查原生入口、iOS 分享扩展及 macOS 库架构，启动临时签名 Mac 应用，在模拟器上检查安装、进程存活与卸载，将各自的 `.app` 打包为 ZIP 并输出 SHA-256。构建通过后仍需在签名真机上测试文件选择、扫码、应用间分享、接收和系统授权。模拟器不能代替相机与实际网络测试。

[Apple HTTPS transfer](.github/workflows/apple-transfer.yml) 在单台 Mac 上创建两个独立的客户端进程。Mac 与 iPhone 模拟器分别用自己的 Flutter 运行器和 Rust 核心，在回环地址双向传输合成文件。测试入口只在工作流的临时目录中替换，协调程序只传递测试元数据，核对双端摘要及模拟器收件箱内容。它跳过真实设备发现和交互式文件选择，不能代替局域网、系统分享菜单和真实相机验证。

### Android

使用 Temurin JDK 25 LTS 运行 Gradle 9.9.4。Android Gradle 插件为 9.5.3，Kotlin 为 2.5.0，使用 AGP 内置的 Kotlin 支持。编译 SDK 为 37.2，最低系统版本为 Android 7.0（API 24），应用目标仍为 API 36。使用 Android Studio 的 SDK Manager 安装 Android SDK Platform 37.2、Build-Tools 37.0.0、Platform-Tools、CMake 4.4.5 和 NDK 30.0.16248370。将 `ANDROID_NDK_HOME` 指向该 NDK 目录。通过 `flutter doctor -v` 确认实际使用的 Java。Flutter 可能会优先使用 Android Studio 自带的 Java。

使用真机 arm64-v8a 或 x86_64 模拟器。Android 编译平台与最低运行版本分开设置，应用的 Java 和 Kotlin 字节码仍以 JVM 17 为目标，原生库仍按 Android API 24 链接。

```sh
rustup target add aarch64-linux-android x86_64-linux-android
cargo install cargo-ndk --locked --version 4.1.2
python3 tool/build_core.py android
cd app
flutter pub get --enforce-lockfile
flutter devices
flutter run --debug -d <设备ID>
```

将最后一行的 `<设备ID>` 替换为上一步列出的实际标识。调试库位于 `app/android/app/src/debug/jniLibs/<ABI>/libeasylink_core.so`。Android 的 INTERNET 权限用于网络收发，CHANGE_WIFI_MULTICAST_STATE 用于 Wi-Fi 组播。仅在前台且已请求发现时持有组播锁。使用真机测试组播，部分模拟器和访客网络会隔离设备。

文件收发不需要相机和录音权限。扫码时单独请求相机权限。媒体共享只在手机点开始并同意授权后采集所选来源，应用进入后台会停止共享。

接收的文件先保存在应用私有文档目录下的 `EasyLink` 文件夹。导出时系统通过 `ACTION_CREATE_DOCUMENT` 让用户选择保存位置，后台逐块复制，不需要共享存储权限。取消选择时保留原文件。卸载应用前请将需保留的文件导出。

## 更新与还原

修改 Rust 后停止调试，重新运行构建脚本，再启动 Flutter，热重载不会替换原生库。若脚本失败请勿沿用旧库进行验收。要恢复纯界面调试，删除对应的本地库（iOS 同时删除对应的 Core.xcconfig），在 `app` 目录依次执行 `flutter clean` 和 `flutter pub get` 后重新运行。以上脚本生成的原生库均由 Git 忽略。
