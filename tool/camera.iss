; Standalone Windows 11 x64 system component. Never run the executable or
; load the COM server during installation. Nothing is read from the app dir.
#ifndef BuildVersion
  #error Specify /DBuildVersion=major.minor.patch.build
#endif
#define Camera AddBackslash(SourcePath) + "..\..\EasyLink-Drivers\windows\camera"
#define ClassId "EDB2BB1A-6B42-4EAB-9F85-2A89C8B2E38F"
#define Owner "EasyLinkLabs.EasyLinkCamera"
#define HasChinese FileExists(AddBackslash(CompilerPath) + "Languages\ChineseSimplified.isl")

[Setup]
AppId={#Owner}
AppName=EasyLink Camera
AppPublisher=EasyLinkLabs
AppPublisherURL=https://github.com/EasyLinkLabs/EasyLink
AppVersion={#BuildVersion}
VersionInfoVersion={#BuildVersion}
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0.22000
PrivilegesRequired=admin
DefaultDirName={commonpf64}\EasyLink\Camera
UsePreviousAppDir=no
DisableDirPage=yes
DisableProgramGroupPage=yes
CloseApplications=no
RestartApplications=no
SetupMutex=Global\EasyLinkCamera.Install.v1
AppMutex=Local\EasyLinkCamera.Active.v1
UninstallDisplayName=EasyLink Camera
OutputDir=..\dist
OutputBaseFilename=EasyLinkCameraSetup
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ShowLanguageDialog=no
UsePreviousLanguage=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
#if HasChinese
Name: "zhCN"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
#else
Name: "zhCN"; MessagesFile: "compiler:Default.isl,windows_zh_CN.isl"
#endif

[Messages]
en.ReadyLabel1=Install [name] for all users. This will not start a video feed.
zhCN.ReadyLabel1=为所有用户安装 [name]。安装后不会自动开启摄像头。
en.FinishedLabelNoIcons=[name] is installed. Return to EasyLink, allow camera use on your phone when pairing and start the virtual camera on your PC.
zhCN.FinishedLabelNoIcons=[name] 已安装。请返回易连，配对时在手机上勾选「允许用作电脑摄像头」，再在电脑上开启虚拟摄像头。
en.ConfirmUninstall=Remove %1 for all users? EasyLink and your files will be kept.
zhCN.ConfirmUninstall=确定为所有用户卸载 %1 吗？易连主程序和文件会保留。

[CustomMessages]
Unsupported=EasyLink Camera requires Windows 11 x64.
Location=EasyLink Camera requires its fixed, non-redirected Program Files location.
Conflict=An existing registration or folder is not managed by EasyLink Camera. Nothing was changed.
Busy=Stop EasyLink Camera and close video applications before continuing.
zhCN.Unsupported=EasyLink Camera 仅支持 Windows 11 x64。
zhCN.Location=请使用原安装包和默认安装位置。组件不支持更改目录或使用目录链接。
zhCN.Conflict=已有其他程序使用此注册或安装目录，未做修改。请联系管理员检查。
zhCN.Busy=请先关闭虚拟摄像头，并退出正在使用它的会议应用。

[Files]
Source: "{#Camera}\build\Release\EasyLinkCameraSource.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Camera}\build\Release\EasyLinkCameraControl.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Camera}\LICENSE.Windows-Camera"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Camera}\LICENSE.WIL"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#Camera}\..\..\LICENSE"; DestDir: "{app}"; Flags: ignoreversion

; No regserver or uninsdeletekey. Delete only still-owned values in [Code].
[Registry]
Root: HKLM64; Subkey: "SOFTWARE\Classes\CLSID\{{{#ClassId}}"; ValueType: string; ValueName: "EasyLinkOwner"; ValueData: "{#Owner}"
Root: HKLM64; Subkey: "SOFTWARE\Classes\CLSID\{{{#ClassId}}\InprocServer32"; ValueType: string; ValueName: "ThreadingModel"; ValueData: "Both"
Root: HKLM64; Subkey: "SOFTWARE\Classes\CLSID\{{{#ClassId}}\InprocServer32"; ValueType: string; ValueName: ""; ValueData: "{app}\EasyLinkCameraSource.dll"

[Code]
const
  ClassKey = 'SOFTWARE\Classes\CLSID\{{#ClassId}}';
  ServerKey = ClassKey + '\InprocServer32';
  UninstallKey = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\{#Owner}_is1';

function FileAttributes(Name: String): Integer;
  external 'GetFileAttributesW@kernel32.dll stdcall';
function OpenForWrite(Name: String; Access, Share, Security, Creation, Flags, Template: LongWord): THandle;
  external 'CreateFileW@kernel32.dll stdcall';
function CloseFileHandle(Handle: THandle): Boolean;
  external 'CloseHandle@kernel32.dll stdcall';

function InitializeSetup: Boolean;
var
  Version: TWindowsVersion;
begin
  GetWindowsVersionEx(Version);
  { Server 2025 is a packaging test host only. Never offer it to end users. }
  Result := (Version.ProductType = 1) or
    (WizardSilent and (Version.Build = 26100) and (GetEnv('RUNNER_ENVIRONMENT') = 'github-hosted'));
  if not Result then SuppressibleMsgBox(CustomMessage('Unsupported'), mbError, MB_OK, IDOK);
end;

function CameraDir: String;
begin
  Result := ExpandConstant('{commonpf64}\EasyLink\Camera');
end;

function Matches(Key, Name, Expected: String): Boolean;
var
  Value: String;
begin
  Result := RegQueryStringValue(HKLM64, Key, Name, Value) and (CompareText(Value, Expected) = 0);
end;

function OwnServer: Boolean;
begin
  Result := Matches(ClassKey, 'EasyLinkOwner', '{#Owner}') and
    Matches(ServerKey, '', CameraDir + '\EasyLinkCameraSource.dll');
end;

function IsLink(Path: String): Boolean;
var
  Attributes: Integer;
begin
  Attributes := FileAttributes(Path);
  Result := (Attributes <> -1) and ((Attributes and $400) <> 0);
end;

function SafePath: Boolean;
var
  Dir: String;
begin
  Dir := CameraDir;
  Result := (CompareText(ExpandConstant('{app}'), Dir) = 0) and
    not IsLink(ExpandConstant('{commonpf64}')) and not IsLink(ExtractFileDir(Dir)) and
    not IsLink(Dir) and not IsLink(Dir + '\EasyLinkCameraSource.dll') and
    not IsLink(Dir + '\EasyLinkCameraControl.exe') and not IsLink(Dir + '\LICENSE') and
    not IsLink(Dir + '\LICENSE.Windows-Camera') and not IsLink(Dir + '\LICENSE.WIL') and
    not IsLink(Dir + '\unins000.exe') and not IsLink(Dir + '\unins000.dat') and
    not IsLink(Dir + '\unins000.msg');
end;

function Busy(Name: String): Boolean;
var
  Handle: THandle;
begin
  Result := False;
  if not FileExists(Name) then Exit;
  { OPEN_EXISTING, exclusive write access, no truncation. }
  Handle := OpenForWrite(Name, $40000000, 0, 0, 3, 0, 0);
  Result := Handle = THandle(-1);
  if not Result then CloseFileHandle(Handle);
end;

function InUse: Boolean;
begin
  Result := Busy(CameraDir + '\EasyLinkCameraSource.dll') or
            Busy(CameraDir + '\EasyLinkCameraControl.exe');
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if not SafePath then
    Result := CustomMessage('Location')
  else if RegKeyExists(HKLM64, ClassKey) or DirExists(ExtractFileDir(CameraDir)) or
          RegKeyExists(HKLM64, UninstallKey) then begin
    { A pre-existing directory or registration must belong to this installer. }
    if not (OwnServer and Matches(ServerKey, 'ThreadingModel', 'Both') and
            RegKeyExists(HKLM64, UninstallKey) and
            FileExists(CameraDir + '\unins000.exe') and FileExists(CameraDir + '\unins000.dat')) then
      Result := CustomMessage('Conflict')
    else if InUse then
      Result := CustomMessage('Busy');
  end;
end;

function InitializeUninstall: Boolean;
begin
  Result := False;
  if not SafePath then SuppressibleMsgBox(CustomMessage('Location'), mbError, MB_OK, IDOK)
  else if InUse then SuppressibleMsgBox(CustomMessage('Busy'), mbError, MB_OK, IDOK)
  else Result := True;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep <> usUninstall then Exit;
  if OwnServer then begin
    RegDeleteValue(HKLM64, ServerKey, '');
    if Matches(ServerKey, 'ThreadingModel', 'Both') then RegDeleteValue(HKLM64, ServerKey, 'ThreadingModel');
    RegDeleteKeyIfEmpty(HKLM64, ServerKey);
  end;
  if Matches(ClassKey, 'EasyLinkOwner', '{#Owner}') then begin
    RegDeleteValue(HKLM64, ClassKey, 'EasyLinkOwner');
    RegDeleteKeyIfEmpty(HKLM64, ClassKey);
  end;
end;
