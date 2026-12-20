# EasyLink（易连）

让 Android、iPhone、Windows 和 Mac 在同一局域网里互传文件，也让安卓手机充当电脑的摄像头和麦克风。

> **开发原型，暂无安装包。** 当前客户端可选取和整理本地文件。设备发现与接收清单预检在独立的 Rust 核心中验证，尚未接入客户端。跨设备收发、摄像头与麦克风仍在开发计划中。

[运行 Flutter 客户端](app/README.md) · [查看开发计划](docs/EasyLink-plan.md)

下面是计划中的完整使用流程。

## 哪些设备要安装？

只需要在参与连接的两台设备上各安装一次 EasyLink。比如要从 iPhone 传照片到 Mac，就在 iPhone 和 Mac 上安装，其他设备不用装。

| 想做什么 | 安装在哪些设备上 | 首次使用时 |
| --- | --- | --- |
| 传文件 | Android、iPhone、Windows、Mac 中任选两台 | 按系统提示允许本地网络访问，选择要发送的文件 |
| 用安卓手机当摄像头 | 安卓手机和 Windows 11 电脑或 Mac | 手机允许使用摄像头，电脑按引导启用摄像头组件 |
| 用安卓手机当麦克风 | 安卓手机和 Windows 11 电脑或 Mac | 手机允许使用麦克风，电脑按引导启用音频组件 |

只传文件时无需安装音视频组件。摄像头和麦克风可以分开使用，只开麦克风时无需打开摄像头。首版 iPhone 只用于文件互传。

## 把手机照片传到电脑

1. 手机和电脑连接同一个可互访的局域网，打开两端的 EasyLink。电脑可使用同一路由器下的有线网络。
2. 手机上点「发送文件」，选好照片，再点电脑名称。
3. 电脑核对发送设备、文件数量和大小，点「接收」。完成后点「打开所在文件夹」。

从电脑发到手机时，把文件拖到电脑客户端，选中手机，再在手机上确认接收。iPhone 接收期间请保持应用在前台。

如果列表里找不到电脑，先确认两端都打开了应用并允许本地网络访问，再用手机扫描电脑显示的连接二维码。访客 Wi-Fi 可能禁止设备互相访问，这时请换到允许设备互访的网络。

## 用安卓手机参加电脑会议

1. 打开两端的 EasyLink。在手机上选择电脑，按需开启「摄像头」「麦克风」或两者。
2. 首次使用时，按手机和电脑上的提示完成授权。等电脑显示手机画面或音量条有变化。
3. 在会议软件的设备设置中，摄像头选择 **EasyLink Camera**，麦克风选择 **EasyLink Microphone**。只开启了一项就只更改那一项。
4. 结束时在手机上点「停止共享」。电脑不能自行启动手机摄像头或麦克风。

## EasyLinkLabs 仓库导航

| 项目 | 当前内容 |
| --- | --- |
| [EasyLink](app/) | Flutter 四端工程、系统选文件和本地清单 |
| [EasyLink-Core](https://github.com/EasyLinkLabs/EasyLink-Core) | LocalSend Rust 模型、设备通告监听及清单预检 |
| [EasyLink-Drivers](https://github.com/EasyLinkLabs/EasyLink-Drivers) | Windows 和 Mac 只读采集设备检查脚本 |
| [EasyLink-Web](https://github.com/EasyLinkLabs/EasyLink-Web) | 中文项目介绍页源码 |
| [EasyLink-Docs](https://github.com/EasyLinkLabs/EasyLink-Docs) | 开发计划、仓库分工和验收表 |

## 开发计划

- [初版计划快照](docs/EasyLink-plan.md) · [查看 PDF](docs/EasyLink-plan.pdf)
- 优先验证 [LocalSend](https://github.com/localsend/localsend) 文件传输核心的复用和兼容性，用 Flutter 重做交互与界面。
- 按四端文件互传、安卓摄像头、安卓麦克风分批交付。系统虚拟设备的安装、授权和签名需经真机验证。

## 开源许可

本仓库原创内容采用 [Apache License 2.0](LICENSE)。LocalSend 的 Rust 核心依赖由 EasyLink-Core 独立管理。第三方项目各自遵循其原有许可。
