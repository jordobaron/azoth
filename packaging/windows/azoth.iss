; The installer of Azoth for Windows, made with Inno Setup 6. Give it the
; version and the full path of the folder of packaging/windows/package.sh.
; Relative paths in this script start at its own folder.
;
;   iscc /DAppVersion=0.1.0 /DSourceDir=C:\path\to\azoth\build\windows azoth.iss

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows"
#endif

[Setup]
; The id stays the same for each version, thus an install upgrades.
AppId={{7A6D65F1-CEB0-4650-96F6-5464BD5BF12E}
AppName=Azoth
AppVersion={#AppVersion}
AppPublisher=Jordan Baron
DefaultDirName={autopf}\Azoth
DefaultGroupName=Azoth
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=..\icon\azoth.ico
UninstallDisplayName=Azoth
UninstallDisplayIcon={app}\azoth.exe
OutputDir=..\..\dist
OutputBaseFilename=Azoth-{#AppVersion}-windows-x64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Azoth"; Filename: "{app}\azoth.exe"
Name: "{autodesktop}\Azoth"; Filename: "{app}\azoth.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\azoth.exe"; Description: "{cm:LaunchProgram,Azoth}"; Flags: nowait postinstall skipifsilent
