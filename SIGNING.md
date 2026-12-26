# 安装包签名和平台分发

未配置签名时，构建和测试仍可运行。从 v0.8.1 开始，临时签名 APK 不能替换官网主通道。Windows 可单独发预览版。v0.8.0 和更早的安卓测试版使用临时签名。首次迁移请先把收件另存到应用外，并确认副本能打开。

两个平台可以分别启用签名。只在 **EasyLinkLabs/EasyLink 的 main** 上运行隔离签名任务。构建和安装测试均不接触签名材料。签名任务使用新的 GitHub 托管运行器，按名称下载同一次构建的中间包并核对摘要，不检出源码、不运行下载的安装程序。最终安装包由 [release.yml](.github/workflows/release.yml) 单独核验并发布。

## 开启方式

1. 在仓库 Settings → Environments 中创建需要的平台环境。将 Deployment branches and tags 限定为 **main 分支**，不要开放同名标签。建议指定独立的签名审核人，禁止自行审批，并保护 main 和工作流文件的修改权限。审批时核对运行来源、提交、变动和依赖版本。
2. 把下表所列内容逐项存入对应环境的 **Environment secrets**。不要把私钥或口令放入普通变量、仓库文件、构建参数、工单、聊天或日志。Android 与 Windows 各有自己的环境，避免使用对其他工作流也可见的同名仓库密钥。
3. 在仓库 Settings → Secrets and variables → Actions → Variables 中设置对应的**仓库变量**为 `true`。开关只认 `true` 或 `false`，留空表示禁用。不要把开关放进环境，任务调度时尚未进入签名环境。
4. 手动运行 [Build APK and Windows EXE](.github/workflows/build.yml)，选择 main。该操作在安卓固定签名、升级和构建检查都通过且版本递增时会触发自动发布。启用签名后缺少密钥、指纹不一致或校验失败都会阻止整次构建发布。请在构建摘要核对签名方式、文件名和 SHA-256。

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

#### 首次初始化 Android 签名

此步骤只需仓库管理员在自己的电脑上做一次。普通用户无需配置签名。已有正式签名时请恢复原密钥，换证会影响覆盖升级。临时签名版换到固定签名版时，请先[备份收件](BUILDS.md)。后续版本必须持续使用同一密钥。

**本地设置向导**

1. 从本仓库下载或检出完整源码，核对并审阅 [签名工具](tool/android_signing.py)。建议使用[构建环境](NATIVE.md)中的 Python 和 JDK（确认能在终端运行 `keytool`），另需准备[GitHub CLI](https://cli.github.com/)、密码管理器及独立加密备份盘。执行 `gh auth login` 登录 GitHub.com 管理员账号。请其他管理员暂停编辑签名环境。
2. Windows 双击 [setup_android_signing.cmd](tool/setup_android_signing.cmd)，Mac 双击 [setup_android_signing.command](tool/setup_android_signing.command)。也可在本机终端进入仓库根目录后运行以下命令，Windows 可用 `py -3` 代替 `python3`。

```sh
python3 -I tool/android_signing.py setup
```

3. 核对账号和仓库。向导会检查仓库变量与环境。环境不存在时会要求确认创建，只允许 `main` 分支。已存在的环境不会被重设。若出现 403，请检查 `gh auth status`、组织授权及该账号对环境、环境密钥和仓库变量的管理权限。若中断时空环境已创建但分支规则尚未添加，请手动只添加 `main` 分支，再运行向导。
4. 输入本机与备份盘的完整目录路径。首次使用请选择两个不同存储卷上未创建的子目录，避开 Git 仓库、同步目录和共享盘。根据提示断网，输入保存在密码管理器中的独立随机口令。工具生成受保护的密钥库，检查私钥是否可用并写入离线备份。重新插入备份盘后再次检查两份密钥库和公开证书指纹。在 Windows 还需确认本机目录只允许自己访问。
5. 弹出备份盘再联网。按提示核对指纹并确认加密上传，GitHub Actions 获准执行的签名任务将可使用该密钥。全部 5 项密钥的回执和环境均核验一致后，输入 `ENABLE EasyLink` 才会设置仓库变量。
6. 最后直接回车跳过构建，或输入 `BUILD EasyLink` 允许启动 `main` 的构建及后续自动发布。仅当构建、固定签名和验证成功，且版本递增时才会公开发布。在 [Build APK and Windows EXE](https://github.com/EasyLinkLabs/EasyLink/actions/workflows/build.yml) 查看进度或手动选择 `main` 运行。请核对新 APK 的证书指纹。

中断后用同一命令、同一密钥库目录和原备份路径继续。若开关已开启，直接核对构建。切勿把密钥、口令或 GitHub 令牌提交到仓库、发给他人或粘贴到聊天中。

**也可以分步操作**

以下分步命令仅用于希望手动管理签名开关的维护者，不需要在向导完成后再运行。

1. 在自己管理的电脑上审阅工具。准备[构建环境](NATIVE.md)中的 Python、JDK 自带的 `keytool`、密码管理器及一块加密离线盘。在本机私有目录和离线盘上各选一个尚不存在的子目录，避开 Git 仓库与云同步目录。两个目录须位于不同存储卷。工具不能判断磁盘是否物理独立，Windows 上还要检查父目录的访问权限。切勿在云开发环境、远程桌面、SSH、CI 或录屏期间操作。
2. 用密码管理器生成并保存独立的随机口令，至少 20 位可打印 ASCII 字符，不含空格。口令与离线盘分开保管。先断网，进入仓库根目录，替换下列示例中的两个绝对路径。Windows 可用 `py -3` 替换 `python3`，路径例如 `C:\Users\me\private\release` 和 `E:\backup\release`。

```sh
python3 -I tool/android_signing.py create /private/keys/release /media/backup/release
python3 -I tool/android_signing.py verify /media/backup/release
```

3. 按提示确认创建并输入口令。工具生成受口令保护的 `EasyLink.p12`，别名为 `easylink-release`，复制到备份目录，对两份文件分别执行本地签名请求测试并核对 `certificate.sha256`。签名请求不会发送。将公开指纹另存到可信记录，重新挂载并验证离线副本，确认指纹相同后断开离线盘。
4. 联网后用有环境管理权限的 GitHub CLI 账号操作。先按前文设置环境，只允许 main 分支，保持仓库变量未设置或为 `false`。请其他管理员暂停编辑同一环境。确认机器上的 `gh` 来源可信，运行以下命令。

```sh
python3 -I tool/android_signing.py upload /private/keys/release
```

5. 核对登录账号、固定目标 `EasyLinkLabs/EasyLink`、环境和待写入名称，用备份记录中的指纹确认。工具只用标准输入向 `gh secret set` 提供内容，由 GitHub CLI 加密上传到环境密钥。此步会将签名材料托管给 GitHub Actions，获准运行的签名任务可解密使用。工具不会把口令、私钥或 Base64 写入命令参数、日志或回执。
6. 全部登记后再按前文开启仓库变量并触发构建。首次启用及后续发布都要核对 Release 中的证书指纹。在测试机连续安装两次不同构建编号的固定签名版本，验证能覆盖升级且应用内文件仍能打开。首次从临时签名迁移前请按[安装说明](BUILDS.md)备份收件。

**中断和恢复**

- 写入离线盘失败时保留原目录。先用 `verify` 检查原件，再用 `python3 -I tool/android_signing.py backup /private/keys/release /media/backup/retry` 复制到新目录。若中断发生在生成指纹文件之前，保留原库，由维护者在本地用 `keytool -list -v -keystore /private/keys/release/EasyLink.p12` 交互核查别名和证书。确认是原件后，在缺失的 `certificate.sha256` 文件中保存该指纹的 64 位小写十六进制值，再验证。不要替换任何已有文件。
- GitHub 返回 403、404 或无法完整检查环境时停止。请检查账号权限、组织授权、环境及分支规则。不要改用仓库级密钥或放宽部署规则。上传前逐项检查名称，成功后记录环境编号、公开指纹、名称和更新时间到本机 `uploaded.jsonl`。重试请使用原目录，工具只补上缺项。GitHub 写入接口可能覆盖同名值，不支持原子地仅新增，所以请勿并行操作。
- 已有同名项、上传后未收到回执或远端记录变化时，工具会拒绝继续。保持开关关闭，核对审计记录和原件，切勿盲删或重新生成。若无法确认某项是否已写入，由环境管理员按上表人工核实、补齐，维护者确认身份和备份后再启用。GitHub 不提供密钥明文下载。
- 工具的离线测试可运行 `python3 -B -m unittest discover -s tool -p test_android_signing.py`。测试使用模拟数据，拦截所有外部命令，不生成密钥，也不访问 GitHub。

### Windows 安装程序签名

环境 `windows-signing`，仓库变量 `ENABLE_WINDOWS_SIGNING`。

| Environment secret | 值 |
| --- | --- |
| `WINDOWS_PFX_BASE64` | 受口令保护、含签名私钥的 PFX 文件的单行 Base64 |
| `WINDOWS_PFX_PASSWORD` | PFX 口令 |
| `WINDOWS_CERT_SHA256` | 代码签名证书的 SHA-256 指纹 |

Windows 运行器使用 PowerShell Authenticode 和 SHA-256 为最终的 `EasyLink-Setup-x64.exe` 签名，检查签名状态为 Valid 且签名证书指纹匹配。证书链须受运行器信任。此配置不向受信任根写入证书，不为安装后的程序文件和驱动另行签名，不处理仅限硬件或云端使用的不可导出私钥。未使用时间戳服务，证书过期后签名验证可能失败。发布者签名也不保证消除 SmartScreen 提示。

客户端内保存 Windows 更新包还需把同一张发布者证书的公开 SHA-256 指纹填入仓库变量 `WINDOWS_PUBLISHER_SHA256`（64 位小写十六进制）。构建时该公开值会写入客户端。不要在仓库变量中存放私钥、口令或 PFX。客户端仅在下载内容、系统 Authenticode 信任状态和指定发布者证书都符合时询问保存位置，不会自动运行安装程序。未设指纹时引导到官网。更换证书时旧客户端会拒绝新证书，需通过独立可信渠道核对并手动升级。

#### Windows 11 摄像头组件

- v0.4 和 v0.5 的 `EasyLinkCameraSetup.exe`、`EasyLinkCameraSource.dll` 和 `EasyLinkCameraControl.exe` 均未单独签名。即便启用主安装程序签名，组件安装时 Windows 仍可能显示未知发布者或阻止执行。请勿关闭系统保护。正式分发前须分别签名并验证组件文件、组件安装包和主程序，再给最终安装包签名。组件安装包签名必须先于客户端固化其摘要。
- 客户端只在用户点击并确认后，校验与主程序同目录的组件安装包 SHA-256，再请求管理员权限。该摘要能检测组件包单独被替换，不能证明主程序的发布者身份。请先独立核对[下载来源和主安装包](BUILDS.md)。
- 组件安装器仅向固定的 `%ProgramFiles%\EasyLink\Camera` 写入程序及许可证。除标准卸载记录外，只注册 64 位 COM 类 `{EDB2BB1A-6B42-4EAB-9F85-2A89C8B2E38F}`，指向该目录内的媒体源 DLL。安装器不加载该 DLL、不启动控制程序，也不执行来自用户目录的注册脚本。已有其他注册、重定向路径或正在占用的程序需要先由维护者或用户处理。
- 卸载时仅清理仍匹配的注册值，保留其他程序后来写入的内容。当前会话的设备由普通用户控制程序管理，不安装常驻系统服务。安装、升级和移除组件都会影响整台电脑。

#### Windows 11 麦克风

v0.5 仅在用户自行安装 [VB-Audio 官方标准版 VB-CABLE](https://vb-audio.com/Cable/) 后提供会议麦克风输出。VB-CABLE 是第三方非开源软件，受[厂商许可](https://vb-audio.com/Services/licensing.htm)约束。易连不打包、代签或安装该驱动。请独立核对下载来源和发布者，系统阻止安装时请保留安全设置。使用方法见[安装说明](BUILDS.md)。

[开源 WaveRT 驱动](https://github.com/EasyLinkLabs/EasyLink-Drivers/tree/main/windows/audio)仍处于实验阶段，尚无 Microsoft 生产签名，不随安装包分发。现有 Windows 签名任务只处理易连主安装程序。即使该任务成功，内核驱动仍需独立完成以下流程。

1. 组织注册 [Microsoft Windows Hardware Developer Program](https://learn.microsoft.com/windows-hardware/drivers/dashboard/hardware-program-register)，按[证书要求](https://learn.microsoft.com/windows-hardware/drivers/dashboard/code-signing-reqs)在硬件开发者账户中关联提交时有效的 EV 代码签名证书。
2. 在目标 Windows 11 版本完成适用的 Windows Hardware Lab Kit（HLK）测试，按 Windows Hardware Compatibility Program（WHCP）要求，经 [Partner Center 提交测试结果和驱动包](https://learn.microsoft.com/windows-hardware/drivers/dashboard/hardware-submission-create)。微软将 [Attestation 签名](https://learn.microsoft.com/windows-hardware/drivers/dashboard/driver-signing-offerings)列为测试用途，本项目不将其作为正式分发依据。
3. 取得并核验 Microsoft 返回的已签名驱动包，在系统默认安全设置下复测安装、更新、卸载、跨用户隔离和实际会议收音。构建机上的 WDK 编译和合成音频测试不能替代这些验证。

## 格式与核验

- 文件的 Base64 值应为单行，不能附带 PEM 标记。Base64 不提供保密性。请在受信任的本地设备上编码并直接保存到环境密钥，注意 GitHub Actions 单个密钥的 48 KB 上限。
- 两个指纹都使用对应公开证书 DER 的 SHA-256 摘要，填写 64 个十六进制字符，去除空格与冒号。不要填写私钥库文件或安装包的摘要。
- 独立检查发布包时，可运行 `apksigner verify --print-certs EasyLink-Android.apk` 或 PowerShell 的 `Get-AuthenticodeSignature .\EasyLink-Setup-x64.exe`。请与维护者保管的可信证书信息对照，勿使用短期保留的 `staging-*` 中间产物分发。

## Apple 签名与分发

[Apple 编译工作流](.github/workflows/apple.yml) 没有发布签名权限。它打包临时签名的 Mac 应用（DMG 与 ZIP）、未签名的 iPhone 真机应用和模拟器应用。预览 DMG 只有应用及「应用程序」快捷方式，不含系统扩展、麦克风安装包或公证票据。只有准备好 Apple Developer 团队、证书、描述文件、公证和真实系统验收环境后，才能分发对应平台的安装包。

### 维护者在 Mac 上构建

使用独立构建目录与同一团队的 **Developer ID Application** 和 **Developer ID Installer** 身份，私钥保留在构建机钥匙串内。不要将证书、私钥、描述文件或公证凭据放进仓库。配置以下两份 Developer ID 分发描述文件。

| 目标 | Bundle ID | 必需能力 |
| --- | --- | --- |
| Mac 宿主 | `io.easylinklabs.easylink` | System Extension 安装权限和团队 App Group |
| 设备扩展 | `io.easylinklabs.easylink.Camera` | 与宿主相同的 App Group |

此处的 Mac App Group 是 `TEAM_ID.io.easylinklabs.easylink`。iPhone 的主程序和分享扩展使用单独的 `group.io.easylinklabs.easylink`，要由同一 Apple 开发团队配置。iOS 测试与正式分发遵循 Xcode、TestFlight 或 App Store 签名流程。

从[平台构建说明](NATIVE.md)生成 Mac 通用 Release 应用，确认同级目录的 EasyLink-Drivers 仓库已检出 `apple.yml` 中的 `MAC_DRIVERS_REV` 提交，且 macos 目录无本地改动。脚本使用环境变量 `TEAM_ID`、`APPLICATION_IDENTITY`、`INSTALLER_IDENTITY`，以及操作员提供的文件路径。需要 Xcode、Python 3、CMake 3.24 及以上。输出目录需为新目录。

```sh
bash tool/mac_package.sh \
  app/build/macos/Build/Products/Release/easylink.app \
  "$HOST_PROFILE" "$EXTENSION_PROFILE" "$OUTPUT"
```

脚本检查宿主描述文件、团队、App Group、扩展权限、过期时间及架构。它在隔离目录签署扩展、嵌套框架与主应用，并生成单独的 EasyLinkMicrophone.pkg。原始应用保持不变，脚本不会安装组件或上传构建。签名产物仍需公证，不能直接作为公开安装包。

### 公证和发布检查

仅在授权的发布机上，使用已配置的 notarytool 钥匙串配置提交应用 ZIP 和独立组件。逐项确认返回 Accepted，审核公证日志。以下命令需要有效的公证配置。

```sh
set -e
repo="$(pwd -P)"
cd "$OUTPUT"
xcrun notarytool submit EasyLink-Mac-notary.zip --keychain-profile "$NOTARY_PROFILE" --wait
xcrun notarytool submit EasyLinkMicrophone.pkg --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple EasyLink.app
xcrun stapler staple EasyLinkMicrophone.pkg
xcrun stapler validate EasyLink.app
xcrun stapler validate EasyLinkMicrophone.pkg
codesign --verify --strict --deep --all-architectures EasyLink.app
pkgutil --check-signature EasyLinkMicrophone.pkg
spctl --assess --type execute --verbose=4 EasyLink.app
spctl --assess --type install --verbose=4 EasyLinkMicrophone.pkg
ditto -c -k --keepParent EasyLink.app EasyLink-Mac.zip
bash "$repo/tool/mac_dmg.sh" distribution EasyLink.app EasyLink-Mac.dmg
xcrun notarytool submit EasyLink-Mac.dmg --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple EasyLink-Mac.dmg
xcrun stapler validate EasyLink-Mac.dmg
codesign --verify --strict EasyLink-Mac.dmg
spctl --assess --type open --context context:primary-signature --verbose=4 EasyLink-Mac.dmg
shasum -a 256 EasyLink-Mac.dmg EasyLink-Mac.zip EasyLinkMicrophone.pkg
```

[DMG 工具](tool/mac_dmg.sh)的 distribution 模式只接受已通过 Gatekeeper 并附有公证票据的 Developer ID 应用。请在仓库根目录开始执行上述命令，保持 TEAM_ID 和 APPLICATION_IDENTITY 已导出。脚本用同一团队的 Developer ID Application 签署磁盘映像，只读挂载并重新核验应用。它不会上传文件。单独提交 DMG 并附票后，文件摘要会改变，请以最后一行的结果为准。保留已附票应用生成的 ZIP，公证前的 ZIP 仅用于提交。

最终验收需在干净的 Mac 上依次检查 Gatekeeper、拒绝授权、更新、激活、移除、重启、断网、跨用户隔离及会议应用实际收音和画面。任何失败都应保留保护设置，停止分发。开发构建的自动检查不等于已取得 Apple 签名或公证。

### iPhone 与 TestFlight

公开的 `EasyLink-iOS-unsigned.ipa` 不能直接安装，也不能上传到 TestFlight。需要 Apple Developer Program 成员资格、App Store Connect 中的应用记录，以及一台装好受支持 Xcode 的 Mac。操作前确认应用的版本与构建号，重复提交同一版本时递增 `app/pubspec.yaml` 中加号后的构建号，并保留归档和调试符号。

1. 在同一开发团队注册 `io.easylinklabs.easylink` 与 `io.easylinklabs.easylink.share`。为 Runner 和 EasyLinkShare 同时启用 App Groups 并选中 `group.io.easylinklabs.easylink`。两个目标各自使用独立钥匙串组。当前导出工具按 App ID 前缀与团队 ID 相同的配置校验。
2. 按 [iOS 构建步骤](NATIVE.md)准备真机 Release 依赖和核心。在 Xcode 打开 `app/ios/Runner.xcworkspace`，两个目标均选择同一个 Team 和自动管理签名。在本机预备好开发、Apple Distribution 身份与匹配的描述文件。先在真机验证扫码、收发、从「照片」或「文件」分享到易连，以及主程序能读取分享列表。
3. 选择 Runner 和通用 iOS 真机目标，执行 Product → Archive。在 Organizer 中找到归档并用 Show in Finder 获取路径。回到仓库根目录，设置 `ARCHIVE` 为本次生成的 .xcarchive 路径，`TEAM_ID` 为团队 ID，`OUTPUT` 为仓库外已存在的私有目录。目标 IPA 文件必须尚不存在。

```sh
python3 -B tool/apple_testflight.py export "$ARCHIVE" "$TEAM_ID" "$OUTPUT/EasyLink-TestFlight.ipa"
shasum -a 256 "$OUTPUT/EasyLink-TestFlight.ipa"
```

[导出工具](tool/apple_testflight.py)只在本机调用 Xcode 的 `app-store-connect` 导出，保留归档中的版本号。它复核归档和导出包内的签名、双目标标识、版本号、团队、共享容器与钥匙串组，并核对导出包的调试权限及主应用的 TestFlight 权限。工具不会申请新权限、上传应用或发放测试邀请。缺少签名配置时请在 Xcode 中修正并重新归档。

确认隐私申报、出口合规及真机验收后，由有发布权限的人员使用 Transporter 上传已核验的 IPA。等 App Store Connect 完成处理，再在 TestFlight 选择测试组。外部测试可能需要 Beta App Review。仅在邀请已经生效后才向用户提供安装入口。
