; Inno Setup 6.3+ (ISCC.exe tool\installer.iss). No network or elevation.
; Stage the redistributable x64 VC++ runtime DLLs beside easylink.exe before
; compiling, or require the Microsoft Visual C++ x64 Redistributable on the PC.
#define Bundle AddBackslash(SourcePath) + "..\app\build\windows\x64\runner\Release"
#define CameraSetup AddBackslash(SourcePath) + "..\dist\EasyLinkCameraSetup.exe"
#if !FileExists(CameraSetup)
  #error Compile tool\camera.iss first and pin its SHA-256 in the Windows app.
#endif
#if !FileExists(Bundle + "\easylink_core.dll")
  #error Missing easylink_core.dll. Stage the release core and rebuild Flutter for Windows.
#endif
#if !FileExists(Bundle + "\easylink.exe") || !FileExists(Bundle + "\flutter_windows.dll") || !FileExists(Bundle + "\data\app.so")
  #error Incomplete Windows x64 Flutter release bundle.
#endif
#define BuildVersion GetVersionNumbersString(Bundle + "\easylink.exe")

[Setup]
AppId=EasyLinkLabs.EasyLink
AppName=EasyLink
AppVersion={#BuildVersion}
VersionInfoVersion={#BuildVersion}
AppPublisher=EasyLinkLabs
AppPublisherURL=https://github.com/EasyLinkLabs/EasyLink
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=lowest
DefaultDirName={localappdata}\Programs\EasyLink
UsePreviousAppDir=yes
UsePreviousTasks=yes
DisableProgramGroupPage=yes
Uninstallable=yes
UninstallDisplayIcon={app}\easylink.exe
OutputDir=..\dist
OutputBaseFilename=EasyLink-Setup-x64
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ShowLanguageDialog=no
UsePreviousLanguage=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
#if FileExists(AddBackslash(CompilerPath) + "Languages\ChineseSimplified.isl")
Name: "zhCN"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
#else
Name: "zhCN"; MessagesFile: "compiler:Default.isl,windows_zh_CN.isl"
#endif

[Messages]
en.ConfirmUninstall=Remove %1 for this user?%n%nEasyLink Camera and VB-CABLE are managed separately and will not be removed.
zhCN.ConfirmUninstall=确定为当前用户卸载 %1 吗？%n%n如已安装 EasyLink Camera 或 VB-CABLE，需单独卸载这些组件。

[CustomMessages]
en.FirstInstall=Install EasyLink %1 for this user.
zhCN.FirstInstall=为当前用户安装 EasyLink %1。
en.ExistingInstall=EasyLink %1 is installed. Finish transfers, then right-click EasyLink in the system tray and choose Exit before installing %2. Your settings will be kept.
zhCN.ExistingInstall=已安装 EasyLink %1。请先完成传输，右键点击系统托盘中的 EasyLink 图标，选择「退出」后再安装 %2。原有设置会保留。
en.TransferOnly=File transfer and preview are ready after setup. No camera or audio driver will be installed.
zhCN.TransferOnly=装好即可传文件和预览。此处不会安装摄像头组件或音频驱动。
en.MeetingHelp=For meetings on Windows 11 x64, open the audio/video preview page in EasyLink to set up the camera or microphone separately.
zhCN.MeetingHelp=想在会议中使用手机？在 Windows 11 x64 上打开易连的「音视频预览」，按需设置摄像头和麦克风。

en.MeetingSetup=Open meeting device setup on first launch (optional)
zhCN.MeetingSetup=启动易连时打开会议设备设置（可选）
en.MeetingShortcut=Check or set up the camera and microphone for meetings
zhCN.MeetingShortcut=检测、安装或修复会议摄像头和麦克风

en.AutoStart=Start EasyLink when I sign in
zhCN.AutoStart=登录 Windows 时启动易连
[Tasks]
Name: "autostart"; Description: "{cm:AutoStart}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "meeting"; Description: "{cm:MeetingSetup}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
; Only the client and the explicitly staged camera package may ship as EXEs.
; Do not pick up a driver, vendor installer or archive from the build tree.
Source: "{#Bundle}\easylink.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Bundle}\*"; Excludes: "*.pdb,*.exp,*.lib,*.exe,*.sys,*.inf,*.cat,*.cab,*.msi,*.zip,*VBCABLE*,*VB-CABLE*,EasyLinkCameraSource.dll"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; The normal per-user installation only copies this package. The app launches
; it separately after explicit consent and verification of its pinned digest.
Source: "{#CameraSetup}"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{userstartup}\EasyLinkLabs.EasyLink"; Filename: "{app}\easylink.exe"; Tasks: autostart
Name: "{userappdata}\Microsoft\Windows\SendTo\EasyLink"; Filename: "{app}\easylink.exe"; Parameters: "--send"
Name: "{userprograms}\EasyLink"; Filename: "{app}\easylink.exe"
Name: "{userprograms}\EasyLink Meeting Setup"; Filename: "{app}\easylink.exe"; Parameters: "--meeting-setup"; Comment: "{cm:MeetingShortcut}"
Name: "{userdesktop}\EasyLink"; Filename: "{app}\easylink.exe"; Tasks: desktopicon

[InstallDelete]
Type: files; Name: "{userstartup}\EasyLinkLabs.EasyLink.lnk"; Tasks: not autostart

[Run]
Filename: "{app}\easylink.exe"; Parameters: "{code:StartOptions}"; Description: "{cm:LaunchProgram,EasyLink}"; Flags: nowait postinstall skipifsilent

[Code]
function StartOptions(Param: String): String;
begin
  Result := '';
  if WizardIsTaskSelected('meeting') then
    Result := '--meeting-setup';
end;

function UpdateReadyMemo(Space, NewLine, MemoUserInfoInfo, MemoDirInfo,
  MemoTypeInfo, MemoComponentsInfo, MemoGroupInfo, MemoTasksInfo: String): String;
var
  Previous: String;
begin
  if GetVersionNumbersString(ExpandConstant('{app}\easylink.exe'), Previous) then
    Result := FmtMessage(CustomMessage('ExistingInstall'), [Previous, '{#BuildVersion}'])
  else
    Result := FmtMessage(CustomMessage('FirstInstall'), ['{#BuildVersion}']);
  Result := Result + NewLine + NewLine + CustomMessage('TransferOnly') +
    NewLine + CustomMessage('MeetingHelp') + NewLine + NewLine + MemoDirInfo;
  if MemoTasksInfo <> '' then Result := Result + NewLine + NewLine + MemoTasksInfo;
end;
