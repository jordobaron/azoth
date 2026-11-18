; The installer of Wyrd for Windows, made with Inno Setup 6. Give it the
; version and the full path of the folder of packaging/windows/package.sh.
; Relative paths in this script start at its own folder.
;
;   iscc /DAppVersion=0.1.0 /DSourceDir=C:\path\to\wyrd\build\windows wyrd.iss

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows"
#endif

[Setup]
; The id stays the same for each version, thus an install upgrades.
AppId={{7A6D65F1-CEB0-4650-96F6-5464BD5BF12E}
AppName=Wyrd
AppVersion={#AppVersion}
AppPublisher=Jordan Baron
DefaultDirName={autopf}\Wyrd
DefaultGroupName=Wyrd
DisableProgramGroupPage=yes
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=..\icon\wyrd.ico
UninstallDisplayIcon={app}\wyrd.exe
OutputDir=..\..\dist
OutputBaseFilename=Wyrd-{#AppVersion}-windows-x64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Wyrd"; Filename: "{app}\wyrd.exe"
Name: "{autodesktop}\Wyrd"; Filename: "{app}\wyrd.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\wyrd.exe"; Description: "{cm:LaunchProgram,Wyrd}"; Flags: nowait postinstall skipifsilent
