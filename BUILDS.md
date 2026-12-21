# 自动构建与测试包

[官网一键下载](https://easylinklabs.github.io/EasyLink-Web/) · [版本记录](https://github.com/EasyLinkLabs/EasyLink/releases)

## 获取测试包

在官网点击对应设备的下载按钮，或直接从下表下载。无需账号。

| 文件 | 适用设备 | 使用方式 |
| --- | --- | --- |
| [EasyLink-Android.apk](https://github.com/EasyLinkLabs/EasyLink/releases/latest/download/EasyLink-Android.apk) | Android 7.0 及以上，arm64-v8a 或 x86_64 | 在测试手机上打开 APK。包含两套 64 位 Flutter、Rust 和 WebRTC 库。 |
| [EasyLink-Setup-x64.exe](https://github.com/EasyLinkLabs/EasyLink/releases/latest/download/EasyLink-Setup-x64.exe) | Windows x64 | 运行当前用户安装程序，可从开始菜单打开，从系统应用列表卸载。 |

这些是开发测试包。从 v0.3.0 起请在[版本记录](https://github.com/EasyLinkLabs/EasyLink/releases)核对实际签名方式。默认 APK 使用临时签名，Windows 安装程序默认没有发布者签名。请核对仓库、提交和校验值，不要关闭系统安全保护。

**Android 升级前先备份。** 临时签名可能随构建变化，首次换成固定签名也可能无法覆盖安装。请先在旧版把要保留的收件另存到系统文件夹，再用系统文件管理器打开备份核实。若旧版另存失败，请先向发送端确认原件还在。若应用里仍有唯一副本，切勿卸载或清除数据。

确认文件已备份后，先直接安装新版。仅在出现签名冲突且确认安装包来源后，才卸载旧版并安装新版。卸载会清除应用内数据。固定签名启用后，请核对两次发布的 APK 证书指纹一致，再直接升级。

如需校验，可下载[最新 SHA-256 清单](https://github.com/EasyLinkLabs/EasyLink/releases/latest/download/SHA256SUMS.txt)。在终端进入下载目录，可用以下命令核对原始文件。

```powershell
Get-FileHash -Algorithm SHA256 .\EasyLink-Setup-x64.exe
Get-FileHash -Algorithm SHA256 .\EasyLink-Android.apk
```

## Windows 11 x64 使用安卓手机麦克风

从 v0.5 起可单独传声音，也可同时传画面。**只想试听时无需安装驱动。** 两端打开「音视频预览」，手机选择麦克风，保留「允许用作电脑麦克风」为未勾选，确认后开始共享。电脑戴好耳机并打开「在电脑上试听」。试听和输出到会议软件不能同时开启。

### 首次用于会议

1. 电脑上点「查看安装步骤」，自行从 [VB-Audio 官网](https://vb-audio.com/Cable/) 下载 Windows 标准版 **VB-CABLE**。这是第三方非开源软件，使用前请确认[厂商许可](https://vb-audio.com/Services/licensing.htm)。易连不附带驱动，不会替你安装。按官网说明完整解压、核对发布者，以管理员身份安装后重启。若系统拦截，请保留安全设置并继续使用易连内的试听。
2. 进入 Windows「设置 → 系统 → 声音」，把默认输出和默认通信输出设为**实际耳机或扬声器**。在「更多声音设置」里也检查一遍。请勿让任何 CABLE 播放设备成为默认输出，也不要开启「侦听此设备」。否则可能把电脑声音传入会议或产生回声。
3. 回到易连，点击「重新检测」。下表中两个 CABLE 名称的方向容易混淆，**会议麦克风选 Output**。

| 设置位置 | 应选设备 |
| --- | --- |
| Windows 默认输出和会议扬声器 | 实际耳机或扬声器 |
| 易连专用播放端，由易连自动选择 | CABLE Input (VB-Audio Virtual Cable) |
| 会议软件的麦克风 | **CABLE Output (VB-Audio Virtual Cable)** |

### 每次开会

1. 保持手机在前台。在「音视频预览」配对时，手机选择「麦克风」，勾选「允许用作电脑麦克风」，确认后开始共享。需要画面时另选摄像头并单独授权。需要调节降噪、回声消除或自动增益时，在共享前打开「声音处理」。
2. 电脑关闭试听，点「开启虚拟麦克风」。在会议软件里选好上表中的麦克风，先看输入电平，再请对方确认能听清。开启时，能访问 CABLE Output 的其他程序也可能听到声音。请勿将其他程序的播放输出设为 CABLE Input。
3. 短暂停顿时在手机点「静音」。同一连接中点「取消静音」会恢复之前开启的声音输出。只想停止给会议软件送声音时，在电脑点「关闭虚拟麦克风」。
4. 电脑点「关闭虚拟麦克风」后可在易连内继续试听。手机点「撤销麦克风授权」会同时停止麦克风采集、试听和输出，需重新配对才能再次开麦。若要结束全部音视频，请在手机点「停止共享」。断开后不会自动重新开启。

**找不到设备或没有声音时**，先检查标准版的两个设备是否都已启用。不要选择 CABLE In 16 Ch 或 A+B、C+D 等其他版本。关闭占用 CABLE Input 的播放软件，检查默认输出、Windows 麦克风权限以及手机和会议软件的静音状态，再点「重新检测」。更新或移除 VB-CABLE 请按厂商说明操作，卸载易连不会移除该驱动。

## Windows 11 x64 可选摄像头

**只传文件或在易连里看预览，无需管理员权限。** 从 v0.4 起，Windows 安装包内附一个独立摄像头组件。安装主程序只会复制组件安装包，不注册摄像头。组件在整台电脑上安装，视频输出由当前用户逐次开启。仅支持原生 x64 Windows 11，会议软件能否识别还需在目标设备上验证。只使用摄像头无需安装 VB-CABLE。

1. 核对主安装包来源和校验值后安装易连。需要在会议软件里使用手机画面时，在电脑端选择「安装虚拟摄像头」。确认 Windows 管理员提示后才会安装。**组件目前未签名**，如果来源不明或系统阻止，请取消，保留系统保护，继续使用应用内预览。
2. 安卓手机与电脑配对，手机勾选「允许用作电脑摄像头」。看到手机视频后，在电脑点击「开启虚拟摄像头」。会议应用中选择 **EasyLink Camera**。开启期间，获得系统相机权限的其他应用也可能访问这路画面。
3. 结束后点击「关闭虚拟摄像头」。找不到设备时，先检查系统相机权限，确认预览有画面，再重新打开会议软件。遇到安装冲突时不要手动删除注册表或替换系统文件。
4. 更新或移除组件前，先关闭虚拟摄像头并让这台电脑上的其他用户停止使用，再退出相关会议软件。断开配对后，在易连中选择「更新或修复」或「卸载组件」。也可以通过 Windows「设置 → 应用 → 已安装的应用」卸载 **EasyLink Camera**。卸载主应用不会自动移除其他用户可能仍在使用的组件。

## 维护

- 推送到 main 时，若修改 app、tool 或构建工作流，就会触发两个独立任务。也可在 Actions 中选择 **Run workflow**。同一分支的新构建会取消旧的在途构建。
- `CORE_REV` 指向 EasyLink-Core 的固定提交。核心仓库单独更新不会改变产物。确认新版本的接口兼容并通过跨语言测试后，再修改工作流里的提交号。
- Android 通过 cargo-ndk 构建两种 ABI，使用 Flutter 的 release 编译模式，校验 APK 签名及核心库是否打包。开发签名不适用于应用商店或正式发布。
- Windows 构建使用固定版本的 EasyLink-Drivers。先编译并测试摄像头源和控制程序，用 [camera.iss](tool/camera.iss) 生成独立安装包，再把其 SHA-256 编入客户端。主程序附带匹配的可再发行运行库，由 [installer.iss](tool/installer.iss) 将组件安装包一起打包。官网仍只需下载一个 EXE。
- 易连安装包不包含 VB-CABLE，也不包含实验性 WaveRT 驱动。Windows 自动化测试可以检查编译、音频缓冲和模拟设备选择。验证实际音频路由还需在 Windows 11 x64 上使用独立安装的标准版 VB-CABLE，分别实测单麦、音画同时开启、试听互斥、静音、撤销和断线，并由会议另一端确认声音和同步情况。
- 在临时目录静默安装主程序，检查应用、通信核心、Flutter 文件以及组件安装包的摘要，确认此时没有安装系统组件。主仓库 main 分支使用一次性 Windows Server 2025 托管运行器额外执行 [组件测试](tool/test_camera_installer.ps1)，检查固定路径、COM 注册、覆盖更新、拒绝冲突与独立卸载。测试不启动摄像头，不代表 Windows 11 真机或会议通话验收通过。
- 发布前在独立的 Android 15 x86_64 模拟器中安装本次构建的 APK。测试任务校验附件来源、SHA-256 和 APK 签名，检查预览入口无需授权，再由 Linux 测试发送端通过 ADB 转发的本地连接发送 1 MiB 合成文件。安卓确认接收，从收件箱另存到系统文件夹，核对导出内容。强制退出并重启后，再检查记录是否保留、接收默认关闭、设备指纹是否一致。该测试的临时环境与签名任务互相隔离。
- [构建工作流](.github/workflows/build.yml) 完成后会触发[发布工作流](.github/workflows/release.yml)。仅接受本仓库 main 分支由推送或手动运行产生的成功构建。发布任务不执行产物，只下载同一构建中的两个固定名称文件，核对 SHA-256 和包内容。发布前检查 APK 包名、构建号与签名，读取实际版本号及公开证书指纹，结合对应的签名任务结果生成发布说明。证书指纹用于核对签名身份，附件摘要用于核对下载内容。
- 验证通过后，先上传 APK、EXE 和校验清单到草稿，再一并公开为最新版本。例如 v0.3.0 的标签仍为 build-N，N 为构建工作流的运行编号，同时作为 Android 版本代码和 Windows 程序版本的第 4 段。测试阶段也使用公开的 Latest 发布，以便官网固定直链始终指向可下载的成对文件。请勿手动把缺少上述文件的版本设为 Latest。
- 需要补发时，在 Actions 里选择 Publish EasyLink installers，输入仍有产物的成功构建的运行 ID（构建记录 URL 的末尾数字）。已公开的相同或更高构建编号不会被覆盖。若需要重新打包，请发起一次新构建。Actions 原始产物保留 30 天，Release 附件独立保存。
- [Windows 生命周期测试](https://github.com/EasyLinkLabs/EasyLink-Docs/actions/workflows/windows.yml)额外检查真实窗口、同版本覆盖安装与卸载。[Android 模拟器测试](https://github.com/EasyLinkLabs/EasyLink-Docs/actions/workflows/android.yml)在独立临时主机使用公开 APK。真机间的文件收发、硬件与系统权限仍需单独验收。

### 发布草稿创建失败时

如果 `Publish EasyLink installers` 已核对产物，在创建草稿时收到 HTTP 403，先确认工作流保留 `contents: write` 且组织允许发布。检查构建期间是否有其他工作流变更。不要把旧构建附到新的 main 提交上，也不要移动已有标签。

1. 在构建记录中核对仓库、分支 main、成功状态、运行编号 N 和完整提交 SHA。若相同或更高编号已公开，停止补发。
2. 有发布权限的维护者可以为该 SHA 建立 `build-N` 标签，使用相同的 SHA 作为目标创建空的发布草稿。已有同名标签或草稿时先核对目标。若不一致，停止并排查。此时保留上一个 Latest。
3. 重新运行失败的发布任务。它会重新验证本次构建、检查草稿目标、上传并核对三份附件，全部完成后再公开。最后从官网两处按钮下载，核对版本与 SHA-256。无需向工作流添加个人令牌。

## 签名和 Apple 构建

[签名配置](SIGNING.md)支持分别开启 Android 固定签名与 Windows 安装程序发布者签名。默认不向构建任务传入密钥。启用任一签名任务后，只有签名和证书校验都成功，才会将对应成品交给自动发布流程。签名不覆盖实验驱动。

[Apple 构建](.github/workflows/apple.yml)与官网两个安装包相互独立。macOS 临时签名应用、iPhone 未签名应用和模拟器应用仅用于开发验证，保留 14 天。iPhone 真机需要匹配的开发团队、共享容器和描述文件。分发 Mac 应用还需 Developer ID 和公证。详见 [Apple 构建步骤](NATIVE.md)。

v0.6 增加了苹果平台的开发测试。iPhone 端支持在易连内选择照片、接收后预览、另存和分享，Mac 端可在 Finder 定位收件。Mac 系统设备需要签名扩展和独立的音频组件。Actions 的临时签名包不包含可启用的系统扩展和音频驱动，[官网苹果专区](https://easylinklabs.github.io/EasyLink-Web/#apple)提供 Mac 临时签名 ZIP 和需开发者签名的 iOS IPA。

[苹果设备使用指南](https://github.com/EasyLinkLabs/EasyLink-Docs/blob/main/apple.md) · [Apple 双向传输检查](.github/workflows/apple-transfer.yml) · [开发者签名与公证](SIGNING.md)
