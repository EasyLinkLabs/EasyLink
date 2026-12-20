; Inno Setup 6.3+ (ISCC.exe tool\installer.iss). No network or elevation.
; Stage the redistributable x64 VC++ runtime DLLs beside easylink.exe before
; compiling, or require the Microsoft Visual C++ x64 Redistributable on the PC.
#define Bundle AddBackslash(SourcePath) + "..\app\build\windows\x64\runner\Release"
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
DisableProgramGroupPage=yes
Uninstallable=yes
UninstallDisplayIcon={app}\easylink.exe
OutputDir=..\dist
OutputBaseFilename=EasyLink-Setup-x64
SetupIconFile=..\app\windows\runner\resources\app_icon.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
#if FileExists(AddBackslash(CompilerPath) + "Languages\ChineseSimplified.isl")
Name: "zhCN"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
#endif

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#Bundle}\*"; Excludes: "*.pdb,*.exp,*.lib"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\EasyLink"; Filename: "{app}\easylink.exe"
Name: "{userdesktop}\EasyLink"; Filename: "{app}\easylink.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\easylink.exe"; Description: "{cm:LaunchProgram,EasyLink}"; Flags: nowait postinstall skipifsilent
