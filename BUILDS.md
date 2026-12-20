# 自动构建与测试包

[官网一键下载](https://easylinklabs.github.io/EasyLink-Web/) · [版本记录](https://github.com/EasyLinkLabs/EasyLink/releases)

## 获取测试包

在官网点击对应设备的下载按钮，或直接从下表下载。无需账号。

| 文件 | 适用设备 | 使用方式 |
| --- | --- | --- |
| [EasyLink-Android.apk](https://github.com/EasyLinkLabs/EasyLink/releases/latest/download/EasyLink-Android.apk) | Android 7.0 及以上，arm64-v8a 或 x86_64 | 在测试手机上打开 APK。包含两个架构的 Flutter 和 Rust 库。 |
| [EasyLink-Setup-x64.exe](https://github.com/EasyLinkLabs/EasyLink/releases/latest/download/EasyLink-Setup-x64.exe) | Windows x64 | 运行当前用户安装程序，可从开始菜单打开，从系统应用列表卸载。 |

这些是开发测试包。APK 使用构建机临时调试证书，跨次构建不能保证覆盖更新。若签名变化，卸载旧包前先将应用内的收件另存到其他目录。Windows 安装程序没有发布者代码签名。请核对仓库、提交和校验值，不要关闭系统安全保护。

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
- [构建工作流](.github/workflows/build.yml) 完成后会触发[发布工作流](.github/workflows/release.yml)。仅接受本仓库 main 分支由推送或手动运行产生的成功构建。发布任务不执行产物，只下载同一构建中的两个固定名称文件，核对 SHA-256 和包内容。
- 验证通过后，先上传 APK、EXE 和校验清单到草稿，再一并公开为最新版本。标签 build-N 的 N 为构建工作流的运行编号。测试阶段也使用公开的 Latest 发布，以便官网固定直链始终指向可下载的成对文件。请勿手动把缺少上述文件的版本设为 Latest。
- 需要补发时，在 Actions 里选择 Publish EasyLink installers，输入仍有产物的成功构建的运行 ID（构建记录 URL 的末尾数字）。已公开的相同或更高构建编号不会被覆盖。若需要重新打包，请发起一次新构建。Actions 原始产物保留 30 天，Release 附件独立保存。
- 安装和文件存在性检查不能替代真机间的文件收发、系统权限或卸载测试。
