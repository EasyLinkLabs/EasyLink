# EasyLink 客户端

当前版本可使用系统文件选择器多选或追加文件、查看总大小、移除单个文件和清空清单。选择文件不会上传或删除原件。清单只保留到应用关闭。客户端尚未接入网络传输或音视频组件。

## 开发与验证

使用 Flutter 3.41.9（Dart 3.11.5）和目标系统工具链。在此目录执行以下命令。

```sh
flutter pub get
flutter analyze
flutter test
flutter devices
flutter run
```

目标平台为 Android、Windows、iOS 和 macOS。Windows 桌面应用需要在 Windows 上构建，Apple 应用需要 macOS 和 Xcode。原生项目为开发模板，未配置发行证书。使用测试中的内存文件可核对选择清单操作，仍需分别在目标平台实测系统文件选择器和沙盒读取。

## 下一步

把 [EasyLink-Core](https://github.com/EasyLinkLabs/EasyLink-Core) 的发现事件接到附近设备列表，区分“尚未连接”和“没找到设备”。确认收发授权、失败和取消行为后，再开放发送按钮。
