# EasyLink 易连

在同一个局域网里传文件，也可以在电脑上预览安卓手机的摄像头画面、试听麦克风。两端各装一次，打开就能用，无需注册账号。

[**官网下载**](https://easylinklabs.github.io/EasyLink-Web/) · [安卓 APK](https://github.com/EasyLinkLabs/EasyLink/releases/latest/download/EasyLink-Android.apk) · [Windows x64 安装程序](https://github.com/EasyLinkLabs/EasyLink/releases/latest/download/EasyLink-Setup-x64.exe) · [安装和升级须知](BUILDS.md)

**目前公开的是 Android 和 Windows 测试版。** 安卓使用临时签名，Windows 安装程序未做发布者签名。升级前请把安卓收件箱中的重要文件另存到应用以外。旧版如果另存失败且没有副本，请勿卸载或清除数据。请保留原文件，不要因安装提示关闭系统安全防护。

| 想做什么 | 当前进展 |
| --- | --- |
| 安卓与 Windows 互传 | 两端都可以发和收，支持多选、安卓系统分享、桌面拖放、进度、取消和重试。跨机型表现仍在验证。 |
| Mac 与 iPhone 传文件 | 已接入同一通信核心、Mac 拖放、iPhone 分享扩展及扫码流程。仅提供开发构建，暂未正式签名分发。 |
| 电脑看手机画面、听手机声音 | 易连内试验功能。只用麦克风时可直接查找电脑，无需打开相机。 |
| 在腾讯会议、Zoom 等应用里选择易连 | [虚拟摄像头和麦克风](https://github.com/EasyLinkLabs/EasyLink-Drivers)仍在单独验证。公开下载包不安装驱动，会议软件暂时无法直接选择。 |

## 第一次传文件

1. 两台设备连接同一个可信网络。电脑用同一路由器下的网线也可以。接收方打开「允许接收文件」并保持应用在前台。
2. 发送方点「选择文件」，也可以在电脑拖入文件，或从安卓相册分享给易连。选好后自动查找附近设备，点对方的设备名。
3. 对照接收端屏幕上的四组收件核对码，确认一致后点「发送」。点「查看完整指纹」可作完整比对。接收方检查来源、文件和大小后点「接收」，也可以拒绝。
4. 电脑上选择保存位置，完成后可打开所在文件夹。安卓端打开「收件箱」查看或另存。关闭接收开关后，下次再开启会生成新的核对码。

### 找不到对方

- 手机发给电脑或另一台手机时，在接收端点「显示收件码」。发送手机选好文件后点「扫码发送」。
- 电脑发给手机时，在电脑选好文件，点「让手机扫码接收」。手机先允许接收，再点「扫码收文件」。回到电脑确认发送，手机核对后接收。
- 两种码均在两分钟内使用。扫码只用来找设备，不能跳过收发确认。当前二维码支持常用的内网 IPv4 地址。若访客 Wi-Fi 禁止设备互访，请换到可互访的网络。

### 传输中断

成功保存的文件保留原样。同名文件自动编号。先在接收端核对已收到的项目，再重传未确认文件。单个未传完的文件会从头开始。未收到确认但已经保存的文件可能产生副本。目前支持单批最多 512 个普通文件，暂不支持文件夹、PIN 和断点续传。

## 预览安卓摄像头和麦克风

1. 两端进入「音视频预览」。电脑点「允许手机配对」，安卓点「查找电脑」选中目标，也可以扫电脑的音视频码。
2. 核对配对码。安卓选择摄像头、麦克风或两者并提交请求。电脑允许后，手机再点「配对码一致，开始共享」并授权。只传文件无需这些权限。
3. 电脑默认不外放，戴好耳机后可开启试听。手机可切换镜头、静音或单独关闭一项。关闭后需要重新配对才能再启用。
4. 预览期间可在右上角切换到文件页收发，停止按钮一直保留。建议安卓端事先选好待发文件，打开系统选择器可能让应用退到后台，届时共享会自动停止。
5. 结束时点「停止共享」。离开预览、安卓切到后台或连接丢失都会停止共享，不会自动恢复。

## 开发与验证

- [构建原生库](NATIVE.md) · [运行客户端测试](app/README.md) · [自动发布](BUILDS.md) · [可选的独立签名任务](SIGNING.md)
- [EasyLink-Core](https://github.com/EasyLinkLabs/EasyLink-Core) 复用 LocalSend 的 Rust 模块，实现局域网发现、HTTPS 收发、校验与安全落盘。Flutter 界面独立实现。[互操作记录](https://github.com/EasyLinkLabs/EasyLink-Docs/blob/main/localsend-check.md)覆盖官方 LocalSend CLI 1.19.1 的 Linux 同机测试。
- [EasyLink-Drivers](https://github.com/EasyLinkLabs/EasyLink-Drivers) 包含 Windows 与 macOS 的虚拟设备、实验客户端以及合成数据测试。公开客户端仅将音视频送到易连内预览。
- [EasyLink-Web](https://github.com/EasyLinkLabs/EasyLink-Web) 由 GitHub Pages 托管，下载按钮直连最新成对发布的安装包。
- [EasyLink-Docs](https://github.com/EasyLinkLabs/EasyLink-Docs) 维护开发计划、自动化验证和真机验收表。[初版 PDF](docs/EasyLink-plan.pdf) 保留原始目标。

本仓库原创代码按 [Apache License 2.0](LICENSE) 发布。第三方依赖各自遵循原有许可。
