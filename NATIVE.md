# Flutter 调试版接入通信核心

这些步骤只用于开发。未放入动态库时，Flutter 界面仍可构建，通信功能不可用。库随调试包一起加载，用户决定何时开始发现或传输。请只使用自己编译且与 Dart 接口匹配的库。

如果只需要测试包，请查看 [官网下载页面](https://easylinklabs.github.io/EasyLink-Web/)。以下命令面向本地开发。

## 准备两个同级仓库
本次验证使用 [EasyLink-Core fa18758](https://github.com/EasyLinkLabs/EasyLink-Core/tree/fa187585854954c1658de552a2959120b733f88f) 和 Flutter 3.41.9。使用其他版本前请确认 C ABI 匹配。

```text
同一目录/
  EasyLink/
    app/
    tool/build_core.py
  EasyLink-Core/
    Cargo.toml
    prepare.sh
```

安装 Python 3.8+、Git、Rust 稳定版和目标平台的 Flutter 开发工具。先在 `EasyLink-Core` 根目录运行 `sh prepare.sh`，Windows 可用 Git Bash。该脚本需要联网获取固定版本的 LocalSend 源码。再回到 `EasyLink` 根目录，按下面的平台步骤构建。Windows 可把 `python3` 换成 `py -3`。

### Windows

使用与 Flutter 目标架构一致的 MSVC Rust 工具链和 Visual Studio 的 C++ 桌面开发组件。

```sh
python3 tool/build_core.py windows
cd app
flutter pub get
flutter run --debug -d windows
```

CMake 的 Debug 安装步骤把 `app/windows/native/easylink_core.dll` 复制到可执行文件旁。若系统询问是否允许入站连接，只选择受信任的专用网络。

### macOS

在 Mac 上使用 Xcode 和对应机器架构的 Rust 工具链。脚本生成单架构开发库。

```sh
python3 tool/build_core.py macos
cd app
flutter pub get
flutter run --debug -d macos
```

Xcode 的 Debug 构建阶段将 `app/macos/native/libeasylink_core.dylib` 嵌入 `Contents/Frameworks`，随应用签名。沙盒允许本地网络收发，以及对用户明确选中的文件和目录进行读写。首次联网可能弹出本地网络授权。

### Android

准备 Android SDK 与 NDK。使用真机 arm64-v8a 或 x86_64 模拟器。下载目标工具链并安装 cargo-ndk，构建时按 Android API 24 链接。

```sh
rustup target add aarch64-linux-android x86_64-linux-android
cargo install cargo-ndk --locked
python3 tool/build_core.py android
cd app
flutter pub get
flutter devices
flutter run --debug -d <设备ID>
```

将最后一行的 `<设备ID>` 替换为上一步列出的实际标识。调试库位于 `app/android/app/src/debug/jniLibs/<ABI>/libeasylink_core.so`。Android 的 INTERNET 权限用于网络收发，CHANGE_WIFI_MULTICAST_STATE 用于 Wi-Fi 组播。仅在前台且已请求发现时持有组播锁。使用真机测试组播，部分模拟器和访客网络会隔离设备。

接收的文件先保存在应用私有文档目录下的 `EasyLink` 文件夹。导出时系统通过 `ACTION_CREATE_DOCUMENT` 让用户选择保存位置，后台逐块复制，不需要共享存储权限。取消选择时保留原文件。卸载应用前请将需保留的文件导出。

### iOS 和发布范围

iOS 目前仅提供本地网络用途说明，尚未接入通信库。后续需要处理设备及模拟器架构、代码签名、iOS 组播授权和真实网络验证。所有平台的正式分发、签名和安装包均不在当前调试流程内。

## 更新与还原

修改 Rust 后停止调试，重新运行构建脚本，再启动 Flutter，热重载不会替换动态库。若脚本失败请勿沿用旧库进行验收。要恢复纯界面调试，删除对应的本地库，在 `app` 目录依次执行 `flutter clean` 和 `flutter pub get` 后重新运行。动态库均由 Git 忽略。
