# EasyLink（易连）

让 Android、iPhone、Windows 和 Mac 在同一局域网里互传文件，也让安卓手机充当电脑的摄像头和麦克风。

> **文件收发开发预览，暂无正式发行版。** Flutter 已通过原生接口接入 Rust 核心。Linux 上两个测试实例完成了组播发现和 HTTPS 文件传输。Windows、macOS、Android 的调试接入仍待实机验证，iOS 目前只有客户端界面。手机摄像头和麦克风尚未实现。

[官网下载](https://easylinklabs.github.io/EasyLink-Web/) · [Android APK](https://github.com/EasyLinkLabs/EasyLink/releases/latest/download/EasyLink-Android.apk) · [Windows x64 EXE](https://github.com/EasyLinkLabs/EasyLink/releases/latest/download/EasyLink-Setup-x64.exe) · [安装须知](BUILDS.md) · [构建含通信核心的调试版](NATIVE.md) · [运行测试](app/README.md) · [开发计划](https://github.com/EasyLinkLabs/EasyLink-Docs)

## 目前怎样传文件

在可信局域网内，让两台设备运行含 EasyLink-Core 的调试版。暂时只支持普通文件，不支持文件夹、断点续传或 PIN。

1. **接收方** 打开「允许接收文件」，保持应用在前台。
2. **发送方** 选择文件，点「查找设备」。等搜索完成，选择接收设备，核对两端显示的接收方指纹，点「发送」。
3. **接收方** 核对来件和文件清单。拒绝不会保存文件。确认接收后，电脑上选择保存位置，Android 上存入应用文档目录，可点「另存已收文件」导出。
4. 同名文件自动保留两份。接收完毕后关闭接收开关。要反向发送文件，先交换两端的接收状态。

找不到对方时，请确认双方在允许设备互访的网络中，接收开关已开启，系统允许应用访问局域网。访客网络可能禁止设备互访。只看到本地清单时，请按构建文档确认原生库已打包。

## 完整版本计划

以下为产品目标，尚未全部上线。

### 哪些设备要安装？

只需要在参与连接的两台设备上各安装一次 EasyLink。比如要从 iPhone 传照片到 Mac，就在 iPhone 和 Mac 上安装，其他设备不用装。

| 想做什么 | 安装在哪些设备上 | 首次使用时 |
| --- | --- | --- |
| 传文件 | Android、iPhone、Windows、Mac 中任选两台 | 按系统提示允许本地网络访问，选择要发送的文件 |
| 用安卓手机当摄像头 | 安卓手机和 Windows 11 电脑或 Mac | 手机允许使用摄像头，电脑按引导启用摄像头组件 |
| 用安卓手机当麦克风 | 安卓手机和 Windows 11 电脑或 Mac | 手机允许使用麦克风，电脑按引导启用音频组件 |

只传文件时无需安装音视频组件。摄像头和麦克风可以分开使用，只开麦克风时无需打开摄像头。首版 iPhone 只用于文件互传。

### 把手机照片传到电脑

1. 手机和电脑连接同一个可互访的局域网，打开两端的 EasyLink。电脑可使用同一路由器下的有线网络。
2. 手机上点「发送文件」，选好照片，再点电脑名称。
3. 电脑核对发送设备、文件数量和大小，点「接收」。完成后点「打开所在文件夹」。

从电脑发到手机时，把文件拖到电脑客户端，选中手机，再在手机上确认接收。iPhone 接收期间请保持应用在前台。

如果列表里找不到电脑，先确认两端都打开了应用并允许本地网络访问，再用手机扫描电脑显示的连接二维码。访客 Wi-Fi 可能禁止设备互相访问，这时请换到允许设备互访的网络。

### 用安卓手机参加电脑会议

1. 打开两端的 EasyLink。在手机上选择电脑，按需开启「摄像头」「麦克风」或两者。
2. 首次使用时，按手机和电脑上的提示完成授权。等电脑显示手机画面或音量条有变化。
3. 在会议软件的设备设置中，摄像头选择 **EasyLink Camera**，麦克风选择 **EasyLink Microphone**。只开启了一项就只更改那一项。
4. 结束时在手机上点「停止共享」。电脑不能自行启动手机摄像头或麦克风。

## EasyLinkLabs 仓库导航

| 项目 | 当前内容 |
| --- | --- |
| [EasyLink](app/) | Flutter 客户端、设备发现、收发确认与保存 |
| [EasyLink-Core](https://github.com/EasyLinkLabs/EasyLink-Core) | LocalSend v2 HTTPS、校验和安全保存 |
| [EasyLink-Drivers](https://github.com/EasyLinkLabs/EasyLink-Drivers) | Windows 和 Mac 只读采集设备检查脚本 |
| [EasyLink-Web](https://github.com/EasyLinkLabs/EasyLink-Web) | 中文项目介绍页源码 |
| [EasyLink-Docs](https://github.com/EasyLinkLabs/EasyLink-Docs) | 开发计划、仓库分工和验收表 |

## 开发计划

- [初版计划快照](docs/EasyLink-plan.md) · [查看 PDF](docs/EasyLink-plan.pdf)
- 继续验证 [LocalSend](https://github.com/localsend/localsend) 文件传输核心的复用和兼容性，用 Flutter 重做交互与界面。
- 按四端文件互传、安卓摄像头、安卓麦克风分批交付。系统虚拟设备的安装、授权和签名需经真机验证。

## 开源许可

本仓库原创内容采用 [Apache License 2.0](LICENSE)。LocalSend 的 Rust 核心依赖由 EasyLink-Core 独立管理。第三方项目各自遵循其原有许可。
