# 自动构建与测试包

[构建记录](https://github.com/EasyLinkLabs/EasyLink/actions/workflows/build.yml) · [工作流源码](.github/workflows/build.yml)

## 获取测试包

登录 GitHub，打开上面的构建记录，选择绿色对勾的运行，向下滚动到 **Artifacts**。单击对应文件下载。每次运行的目标保留时间为 30 天，仓库设置可进一步限制。

| 文件 | 适用设备 | 使用方式 |
| --- | --- | --- |
| `EasyLink-Android.apk` | Android 7.0 及以上，arm64-v8a 或 x86_64 | 在测试手机上打开 APK。包含两个架构的 Flutter 和 Rust 库。 |
| `EasyLink-Setup-x64.exe` | Windows x64 | 运行当前用户安装程序，可从开始菜单打开，从系统应用列表卸载。 |

这些是开发测试包。APK 使用构建机临时调试证书，跨次构建不能保证覆盖更新。若签名变化，卸载旧包前先将应用内的收件另存到其他目录。Windows 安装程序没有发布者代码签名。请核对仓库、提交和校验值，不要关闭系统安全保护。

在运行摘要中查找 SHA-256 值。在终端进入下载目录，可用以下命令核对原始文件。

```powershell
Get-FileHash -Algorithm SHA256 .\EasyLink-Setup-x64.exe
Get-FileHash -Algorithm SHA256 .\EasyLink-Android.apk
```

## 维护

- 推送到 main 时，若修改 app、tool 或构建工作流，就会触发两个独立任务。也可在 Actions 中选择 **Run workflow**。同一分支的新构建会取消旧的在途构建。
- `CORE_REV` 指向 EasyLink-Core 的固定提交。核心仓库单独更新不会改变产物。确认新版本的接口兼容并通过跨语言测试后，再修改工作流里的提交号。
- Android 通过 cargo-ndk 构建两种 ABI，使用 Flutter 的 release 编译模式，校验 APK 签名及核心库是否打包。开发签名不适用于应用商店或正式发布。
- Windows 通过 Visual Studio 编译，附带匹配的可再发行运行库，再用 Inno Setup 生成安装程序。在临时目录静默安装，并检查应用程序、通信核心和 Flutter 文件。
- 工作流只上传测试产物，不自动创建 GitHub Release。安装和文件存在性检查不能替代真机间的文件收发、系统权限或卸载测试。
