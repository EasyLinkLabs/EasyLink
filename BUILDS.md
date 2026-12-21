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

## 维护

- 推送到 main 时，若修改 app、tool 或构建工作流，就会触发两个独立任务。也可在 Actions 中选择 **Run workflow**。同一分支的新构建会取消旧的在途构建。
- `CORE_REV` 指向 EasyLink-Core 的固定提交。核心仓库单独更新不会改变产物。确认新版本的接口兼容并通过跨语言测试后，再修改工作流里的提交号。
- Android 通过 cargo-ndk 构建两种 ABI，使用 Flutter 的 release 编译模式，校验 APK 签名及核心库是否打包。开发签名不适用于应用商店或正式发布。
- Windows 通过 Visual Studio 编译，附带匹配的可再发行运行库，再用 Inno Setup 生成安装程序。在临时目录静默安装，并检查应用程序、通信核心和 Flutter 文件。
- 发布前在独立的 Android 15 x86_64 模拟器中安装本次构建的 APK。测试任务校验附件来源、SHA-256 和 APK 签名，检查预览入口无需授权，再由 Linux 测试发送端通过 ADB 转发的本地连接发送 1 MiB 合成文件。安卓确认接收，从收件箱另存到系统文件夹，核对导出内容。强制退出并重启后，再检查记录是否保留、接收默认关闭、设备指纹是否一致。该测试的临时环境与签名任务互相隔离。
- [构建工作流](.github/workflows/build.yml) 完成后会触发[发布工作流](.github/workflows/release.yml)。仅接受本仓库 main 分支由推送或手动运行产生的成功构建。发布任务不执行产物，只下载同一构建中的两个固定名称文件，核对 SHA-256 和包内容。发布前检查 APK 包名、构建号与签名，读取实际版本号及公开证书指纹，结合对应的签名任务结果生成发布说明。证书指纹用于核对签名身份，附件摘要用于核对下载内容。
- 验证通过后，先上传 APK、EXE 和校验清单到草稿，再一并公开为最新版本。例如 v0.3.0 的标签仍为 build-N，N 为构建工作流的运行编号，同时作为 Android 版本代码和 Windows 程序版本的第 4 段。测试阶段也使用公开的 Latest 发布，以便官网固定直链始终指向可下载的成对文件。请勿手动把缺少上述文件的版本设为 Latest。
- 需要补发时，在 Actions 里选择 Publish EasyLink installers，输入仍有产物的成功构建的运行 ID（构建记录 URL 的末尾数字）。已公开的相同或更高构建编号不会被覆盖。若需要重新打包，请发起一次新构建。Actions 原始产物保留 30 天，Release 附件独立保存。
- [Windows 生命周期测试](https://github.com/EasyLinkLabs/EasyLink-Docs/actions/workflows/windows.yml)额外检查真实窗口、同版本覆盖安装与卸载。[Android 模拟器测试](https://github.com/EasyLinkLabs/EasyLink-Docs/actions/workflows/android.yml)在独立临时主机使用公开 APK。真机间的文件收发、硬件与系统权限仍需单独验收。


## 签名和 Apple 构建

[签名配置](SIGNING.md)支持分别开启 Android 固定签名与 Windows 安装程序发布者签名。默认不向构建任务传入密钥。启用任一签名任务后，只有签名和证书校验都成功，才会将对应成品交给自动发布流程。签名不覆盖实验驱动。

[Apple 构建](.github/workflows/apple.yml)与官网两个安装包相互独立。macOS 临时签名应用、iPhone 未签名应用和模拟器应用仅用于开发验证，保留 14 天。iPhone 真机需要匹配的开发团队、共享容器和描述文件。分发 Mac 应用还需 Developer ID 和公证。详见 [Apple 构建步骤](NATIVE.md)。
