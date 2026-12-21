# EasyLink 客户端

[English](README.md) · 简体中文

此目录包含 Flutter 工程。调试版可加载配套的 [EasyLink-Core](https://github.com/EasyLinkLabs/EasyLink-Core/tree/2575f76da82bf7572cf3fd15f20548b7a8177f63)。未加载时仍可操作本地文件清单，不会显示虚构设备或发送成功提示。

## 开发

使用 Flutter 3.41.9（Dart 3.11.5）。请先看 [平台构建说明](../NATIVE.md) 准备原生库，再在本目录运行以下命令。

```sh
flutter pub get
flutter analyze
flutter test
flutter run --debug
```

默认测试包含设备名与指纹信任、安全存储异常回退、窄屏与桌面交互、传输记录与清理、速度估算与停滞提示、文件清单、系统分享、进度和重试、收件码校验、预览配对与权限、断连清理及共享时的收件界面。摄像头测试包括双方授权、旧版预览协商、镜像和补光灯、接收轨道绑定、断流超时、组件安装确认与撤权。Dart 测试用模拟的 Windows 进程和插件接口验证状态，真实媒体源和 WebRTC 桥由 [EasyLink-Drivers](https://github.com/EasyLinkLabs/EasyLink-Drivers) 单独验证。麦克风覆盖独立授权与撤回、音频处理选项、独立试听、静音和恢复、设备变化及授权失效，音量表基于真实 WebRTC 统计。没有提供原生库路径时，跨语言传输测试会跳过。

## Linux 本机联调

以下命令从当前 app 目录运行，要求两个仓库位于同一父目录。首次准备核心依赖需要联网。原生测试会开启一个临时 HTTPS 接收端并通告，请只在可信网络中运行。

```sh
(cd ../../EasyLink-Core && sh prepare.sh && cargo build --locked)
flutter pub get
flutter test --dart-define=EASYLINK_TEST_CORE="$(realpath ../../EasyLink-Core/target/debug/libeasylink_core.so)" --dart-define=EASYLINK_TEST_MULTICAST=true
```

当环境不支持组播时，可去掉最后一个参数，仍会通过回环地址进行 HTTPS 收发。测试先验证过期收件码与错误指纹无法提交请求，随后拒收一批文件，再接收同一批文件。检查现有文件保留、中文文件名、空文件和 600,000 字节二进制文件的完整性。

启用组播参数后额外检查客户端不会列出本机。在同一主机上检查两个独立进程同时收发可运行[双向测试](https://github.com/EasyLinkLabs/EasyLink-Docs/blob/main/tools/duplex.py)。

Linux 是开发测试环境。Windows、macOS、Android 和 iOS 的权限、签名和生命周期仍需分别验收。
