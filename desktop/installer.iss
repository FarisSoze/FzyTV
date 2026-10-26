; FzyTV for Windows - installer (Inno Setup 6). Version comes from the VER environment variable.
#define MyVer GetEnv("VER")

[Setup]
AppId={{6F1B6C1E-3A57-4F0B-9E4D-2C8A5B7D1F30}
AppName=FzyTV
AppVersion={#MyVer}
AppPublisher=Faris
DefaultDirName={autopf}\FzyTV
DefaultGroupName=FzyTV
DisableProgramGroupPage=yes
OutputDir=.
OutputBaseFilename=FzyTV-Windows-v{#MyVer}-Setup
SetupIconFile=windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\FzyTV.exe
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequiredOverridesAllowed=dialog
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\FzyTV"; Filename: "{app}\FzyTV.exe"
Name: "{autodesktop}\FzyTV"; Filename: "{app}\FzyTV.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\FzyTV.exe"; Description: "{cm:LaunchProgram,FzyTV}"; Flags: nowait postinstall skipifsilent
