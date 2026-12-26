# EasyLink 客户端

[English](README.md) · 简体中文

EasyLink 的桌面端和移动端共用这套 Flutter 界面，文件传输由 Rust 核心 [EasyLink-Core](https://github.com/EasyLinkLabs/EasyLink-Core) 提供。安装和会议设置见[使用说明](../README.zh-CN.md)。

## 开发

请按[构建配置](../.github/workflows/build.yml)中的版本安装 Flutter 和 Rust。Flutter 已包含配套的 Dart SDK。按照[平台构建说明](../NATIVE.md)准备原生库后，在本目录运行以下命令。

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
flutter run --debug --no-pub
```

默认测试包含设备名与指纹信任、安全存储异常回退、窄屏与桌面交互、传输记录与清理、速度估算与停滞提示、文件清单、系统分享、进度和重试、收件码校验、预览配对与权限、断连清理及共享时的收件界面。摄像头测试包括双方授权、旧版预览协商、镜像和补光灯、接收轨道绑定、断流超时、组件安装确认与撤权。Dart 测试用模拟的 Windows 进程和插件接口验证状态，真实媒体源和 WebRTC 桥由 [EasyLink-Drivers](https://github.com/EasyLinkLabs/EasyLink-Drivers) 单独验证。麦克风覆盖独立授权与撤回、音频处理选项、独立试听、静音和恢复、设备变化及授权失效，音量表基于真实 WebRTC 统计。没有提供原生库路径时，跨语言传输测试会跳过。

## Linux 本机联调

将 EasyLink-Core 放在与本仓库同级的目录，并切换到构建配置中的 `CORE_REV` 提交。在当前 app 目录运行以下命令。首次准备核心依赖需要联网。原生测试会开启一个临时 HTTPS 接收端并通告，请只在可信网络中运行。

```sh
(cd ../../EasyLink-Core && sh prepare.sh && cargo build --locked)
flutter pub get --enforce-lockfile
flutter test --no-pub --dart-define=EASYLINK_TEST_CORE="$(realpath ../../EasyLink-Core/target/debug/libeasylink_core.so)" --dart-define=EASYLINK_TEST_MULTICAST=true
```

当环境不支持组播时，可去掉最后一个参数，仍会通过回环地址进行 HTTPS 收发。测试先验证过期收件码与错误指纹无法提交请求，随后拒收一批文件，再接收同一批文件。检查现有文件保留、中文文件名、空文件和 600,000 字节二进制文件的完整性。

启用组播参数后额外检查客户端不会列出本机。在同一主机上检查两个独立进程同时收发可运行[双向测试](https://github.com/EasyLinkLabs/EasyLink-Docs/blob/main/tools/duplex.py)。

Linux 是开发测试环境。Windows、macOS、Android 和 iOS 的权限、签名和生命周期仍需分别验收。
