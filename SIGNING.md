# Android 和 Windows 安装包签名

默认提供 Android 临时测试签名和未签名的 Windows x64 安装程序。无需创建环境、填写密钥或等待签名审批。Android 预览签名可能随构建更换，签名不同时请先另存应用内文件，再卸载旧版本。

两个平台可以分别启用签名。只在 **EasyLinkLabs/EasyLink 的 main** 上运行隔离签名任务。构建和安装测试均不接触签名材料。签名任务使用新的 GitHub 托管运行器，按名称下载同一次构建的中间包并核对摘要，不检出源码、不运行下载的安装程序。最终安装包由 [release.yml](.github/workflows/release.yml) 单独核验并发布。

## 开启方式

1. 在仓库 Settings → Environments 中创建需要的平台环境。将 Deployment branches and tags 限定为 **main 分支**，不要开放同名标签。建议指定独立的签名审核人，禁止自行审批，并保护 main 和工作流文件的修改权限。审批时核对运行来源、提交、变动和依赖版本。
2. 把下表所列内容逐项存入对应环境的 **Environment secrets**。不要把私钥或口令放入普通变量、仓库文件、构建参数、工单、聊天或日志。Android 与 Windows 各有自己的环境，避免使用对其他工作流也可见的同名仓库密钥。
3. 在仓库 Settings → Secrets and variables → Actions → Variables 中设置对应的**仓库变量**为 `true`。开关只认 `true` 或 `false`，留空表示禁用。不要把开关放进环境，任务调度时尚未进入签名环境。
4. 手动运行 [Build APK and Windows EXE](.github/workflows/build.yml)，选择 main。该操作在两端都通过后会触发自动发布。启用签名后缺少密钥、指纹不一致或校验失败都会阻止整次构建发布。请在构建摘要核对签名方式、文件名和 SHA-256。

### Android 持续签名

环境 `android-signing`，仓库变量 `ENABLE_ANDROID_SIGNING`。

| Environment secret | 值 |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | 包含签名私钥的 JKS 或 PKCS#12 文件的单行 Base64 |
| `ANDROID_STORE_PASSWORD` | 密钥库口令 |
| `ANDROID_KEY_ALIAS` | 签名密钥别名 |
| `ANDROID_KEY_PASSWORD` | 对应私钥口令，若与密钥库口令相同也需单独设置 |
| `ANDROID_CERT_SHA256` | 对应签名证书的 SHA-256 指纹 |

先验证 Android 安装包与 ARM64、x86_64 两套库，再由独立运行器用 Android SDK 的 apksigner 替换测试签名。密钥库仅在运行器私有临时文件内短暂存在。最终仅接受一个签名人，且证书指纹必须匹配。请离线备份原始密钥库和口令，后续更新保持相同签名身份。关闭此开关、改用其他签名或从预览签名首次切换时，旧包可能无法直接升级。

### Windows 安装程序签名

环境 `windows-signing`，仓库变量 `ENABLE_WINDOWS_SIGNING`。

| Environment secret | 值 |
| --- | --- |
| `WINDOWS_PFX_BASE64` | 受口令保护、含签名私钥的 PFX 文件的单行 Base64 |
| `WINDOWS_PFX_PASSWORD` | PFX 口令 |
| `WINDOWS_CERT_SHA256` | 代码签名证书的 SHA-256 指纹 |

Windows 运行器使用 PowerShell Authenticode 和 SHA-256 为最终的 `EasyLink-Setup-x64.exe` 签名，检查签名状态为 Valid 且签名证书指纹匹配。证书链须受运行器信任。此配置不向受信任根写入证书，不为安装后的程序文件和驱动另行签名，不处理仅限硬件或云端使用的不可导出私钥。未使用时间戳服务，证书过期后签名验证可能失败。发布者签名也不保证消除 SmartScreen 提示。

## 格式与核验

- 文件的 Base64 值应为单行，不能附带 PEM 标记。Base64 不提供保密性。请在受信任的本地设备上编码并直接保存到环境密钥，注意 GitHub Actions 单个密钥的 48 KB 上限。
- 两个指纹都使用对应公开证书 DER 的 SHA-256 摘要，填写 64 个十六进制字符，去除空格与冒号。不要填写私钥库文件或安装包的摘要。
- 独立检查发布包时，可运行 `apksigner verify --print-certs EasyLink-Android.apk` 或 PowerShell 的 `Get-AuthenticodeSignature .\EasyLink-Setup-x64.exe`。请与维护者保管的可信证书信息对照，勿使用短期保留的 `staging-*` 中间产物分发。
