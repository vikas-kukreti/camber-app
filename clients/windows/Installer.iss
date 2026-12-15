#define AppName GetStringFileInfo("..\..\build\Camber.Desktop.exe", "ProductName")
#define AppVersion GetVersionNumbersString("..\..\build\Camber.Desktop.exe")

[Setup]
AppId=app.focuscore.planner
AppMutex=Local\app.focuscore.planner
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#AppName}
AppSupportURL=https://github.com/vikas-kukreti/camber-app
DefaultDirName={localappdata}\Programs\{#AppName}
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableWelcomePage=yes
WizardStyle=modern
WizardImageFile=Setup.png
WizardSmallImageFile=SetupSmall.png
UninstallDisplayIcon={app}\{#AppName}.Desktop.exe
SetupIconFile=App.ico
OutputDir=..\..\installer
OutputBaseFilename={#AppName}-windows-x64
Compression=lzma2
SolidCompression=yes
CloseApplications=no

[Messages]
ReadyLabel1=Setup will install [name] for your Windows account.

[Files]
Source: "..\..\build\*"; DestDir: "{app}"; Excludes: "*.pdb"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{userprograms}\{#AppName}"; Filename: "{app}\{#AppName}.Desktop.exe"

[Run]
Filename: "{app}\{#AppName}.Desktop.exe"; Description: "Open {#AppName}"; Flags: postinstall nowait skipifsilent
