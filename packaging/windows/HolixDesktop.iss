; Inno Setup script for Holix Desktop.
; Build with packaging\windows\build-setup.ps1 on Windows.

#define AppName "Holix Desktop"
#define AppVersion "1.0.0"
#define AppPublisher "Holix"
#define AppExe "HolixDesktop.exe"

[Setup]
AppId={{8F3C1A2E-4B7D-4E91-9C55-1A2B3C4D5E6F}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppPublisher}
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
OutputDir=..\..\dist
OutputBaseFilename=HolixDesktop-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\{#AppExe}

[Files]
Source: "..\..\dist\windows\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Создать ярлык на рабочем столе"; GroupDescription: "Дополнительно:"

[Run]
Filename: "{cmd}"; Parameters: "/C mkdir ""{userappdata}\HolixDialogue\agent"" 2>nul & set ""HOLIX_HOME={userappdata}\HolixDialogue\agent""&& ""{app}\holix\holix.exe"" bootstrap -y --skip-telegram --skip-mikrollm --skip-search --skip-lsp --profile dialogue --lang ru & echo ok> ""{userappdata}\HolixDialogue\agent\.bootstrapped"""; Flags: runasoriginaluser waituntilterminated; StatusMsg: "Настройка агента Holix..."
Filename: "{app}\{#AppExe}"; Description: "Запустить {#AppName}"; Flags: nowait postinstall skipifsilent
