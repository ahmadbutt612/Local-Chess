; Inno Setup script: packs the Flutter Windows build into one LocalChess-Setup.exe.
; Build with:  ISCC.exe /DAppVersion=1.1.0 installer\LocalChess.iss
; (after `flutter build windows`; tool\release.ps1 does all of this).
; The in-app updater runs it with /SILENT, then it restarts Local Chess.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

[Setup]
AppId={{8F6A3C2E-6B1D-4C3A-9E7B-3D2A1F5C9B10}
AppName=Local Chess
AppVersion={#AppVersion}
VersionInfoVersion={#AppVersion}
AppPublisher=Local Chess
DefaultDirName={autopf}\Local Chess
DefaultGroupName=Local Chess
DisableProgramGroupPage=yes
OutputDir=..\dist
OutputBaseFilename=LocalChess-Setup
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\LocalChess.exe
UninstallDisplayName=Local Chess
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
; Admin is needed to add the Windows Firewall rule that lets opponents connect.
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; Microsoft C++ runtime (app-local), so it runs on PCs without the VC++ redistributable.
Source: "crt\*.dll"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{autoprograms}\Local Chess"; Filename: "{app}\LocalChess.exe"
Name: "{autodesktop}\Local Chess"; Filename: "{app}\LocalChess.exe"; Tasks: desktopicon

[Run]
; Allow incoming game connections on every network type (Wi-Fi, hotspot, LAN).
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""Local Chess"""; Flags: runhidden waituntilterminated
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""Local Chess"" dir=in action=allow program=""{app}\LocalChess.exe"" enable=yes profile=any"; Flags: runhidden waituntilterminated
Filename: "{app}\LocalChess.exe"; Description: "{cm:LaunchProgram,Local Chess}"; Flags: nowait postinstall skipifsilent
; In-app updates run setup silently: start the new version afterwards, as the
; user (not as administrator).
Filename: "{app}\LocalChess.exe"; Flags: nowait skipifnotsilent runasoriginaluser

[UninstallRun]
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""Local Chess"""; Flags: runhidden; RunOnceId: "DelFirewallRule"
