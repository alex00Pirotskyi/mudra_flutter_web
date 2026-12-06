; Per-user Windows x64 installer. Includes the complete Flutter release directory.
[Setup]
#ifdef SignedRelease
SignTool=mudra
SignedUninstaller=yes
#endif
AppId={{7D594B34-D23B-4B57-AEB4-41B469303583}
AppName=Mudra Bridge
#ifndef BridgeRevision
#define BridgeRevision "local"
#endif
AppVersion=0.1.0+{#BridgeRevision}
AppPublisher=Mudra
AppPublisherURL=https://mudra-web.alex-pirotskiy.workers.dev/
AppSupportURL=https://mudra-web.alex-pirotskiy.workers.dev/
DefaultDirName={localappdata}\Programs\Mudra Bridge
DefaultGroupName=Mudra Bridge
DisableProgramGroupPage=yes
DisableDirPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir=..\dist
OutputBaseFilename=MudraBridgeSetup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\mudra_bridge.exe
CloseApplications=yes
RestartApplications=no

[Files]
Source: "..\bridge\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\Mudra Bridge"; Filename: "{app}\mudra_bridge.exe"; WorkingDir: "{app}"
Name: "{autodesktop}\Mudra Bridge"; Filename: "{app}\mudra_bridge.exe"; WorkingDir: "{app}"

[Run]
Filename: "{app}\mudra_bridge.exe"; Description: "{cm:LaunchProgram,Mudra Bridge}"; Flags: nowait postinstall skipifsilent
