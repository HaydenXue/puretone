; MELUNE (弥音) Windows x64 Official Inno Setup 6 Installer
#ifndef MyAppVersion
  #define MyAppVersion "3.0.0-beta.10"
#endif
#ifndef SourceBuildDir
  #define SourceBuildDir "..\..\build\windows\x64\runner\Release"
#endif
#ifndef OutputDirPath
  #define OutputDirPath "..\..\..\dist-windows"
#endif
#ifndef OutputBaseName
  #define OutputBaseName "MELUNE-v3.0.0-beta.10-Windows-x64-Setup"
#endif

[Setup]
AppId={{8E6B3A92-4D1F-4C7A-9B55-2F8E1D0C5A38}
AppName=弥音 MELUNE
AppVerName=弥音 MELUNE {#MyAppVersion}
AppPublisher=HaydenXue
AppPublisherURL=https://github.com/HaydenXue/puretone
AppSupportURL=https://github.com/HaydenXue/puretone/issues
VersionInfoVersion=3.0.0.316
DefaultDirName={autopf}\MELUNE
DefaultGroupName=弥音 MELUNE
DisableProgramGroupPage=yes
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutputDirPath}
OutputBaseFilename={#OutputBaseName}
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\MELUNE.exe
UninstallDisplayName=弥音 MELUNE
Compression=lzma2/fast
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes

[Languages]
Name: "default"; MessagesFile: "compiler:Default.isl"

[Messages]
SetupAppTitle=安装 - 弥音 MELUNE
SetupWindowTitle=安装 - %1
ButtonNext=下一步(&N) >
ButtonBack=< 上一步(&B)
ButtonInstall=立即安装(&I)
ButtonFinish=完成(&F)
ButtonCancel=取消
ButtonBrowse=浏览(&R)...
WelcomeLabel1=欢迎使用 弥音 MELUNE 安装向导
WelcomeLabel2=本向导将在您的电脑上安装 %1。%n%n安装前建议先关闭正在运行的旧版弥音客户端。
ClickNext=点击“下一步”继续，或点击“取消”退出安装。
SelectDirDesc=您希望将 弥音 MELUNE 安装在何处？
SelectDirLabel3=安装程序会将 %1 安装在以下文件夹中。
SelectTasksDesc=请选择附加配置项：
SelectTasksLabel2=选择安装 %1 时要执行的附加任务，然后点击“下一步”：
ReadyLabel1=已准备好在您的电脑上安装 %1。
InstallingLabel=正在安装 %1，请稍候...
FinishedHeadingLabel=%1 安装完成
FinishedLabel=已在您的电脑上完成安装 %1。可通过桌面或开始菜单图标启动应用。

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式(&D)"; GroupDescription: "桌面与快捷方式:"
Name: "firewallrule"; Description: "添加 Windows 防火墙局域网放行规则（保障「弥音接力」手机与电脑秒连互通）"; GroupDescription: "多端接力网络配置:"; Check: IsAdminInstallMode

[Files]
Source: "{#SourceBuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\弥音 MELUNE"; Filename: "{app}\MELUNE.exe"
Name: "{autodesktop}\弥音 MELUNE"; Filename: "{app}\MELUNE.exe"; Tasks: desktopicon

[Run]
Filename: "netsh.exe"; Parameters: "advfirewall firewall delete rule name=""MELUNE Connect"""; Flags: runhidden waituntilterminated; Tasks: firewallrule; StatusMsg: "正在配置弥音接力局域网防火墙规则..."
Filename: "netsh.exe"; Parameters: "advfirewall firewall add rule name=""MELUNE Connect"" dir=in action=allow program=""{app}\MELUNE.exe"" enable=yes profile=any"; Flags: runhidden waituntilterminated; Tasks: firewallrule; StatusMsg: "正在配置弥音接力局域网防火墙规则..."
Filename: "{app}\MELUNE.exe"; Description: "立即启动 弥音 MELUNE"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "netsh.exe"; Parameters: "advfirewall firewall delete rule name=""MELUNE Connect"""; Flags: runhidden waituntilterminated; RunOnceId: "DelMeluneFirewall"; Check: IsAdminInstallMode
