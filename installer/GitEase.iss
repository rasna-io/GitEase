; GitEase Windows installer.
; Compiled by Scripts\Build-Release.ps1 -Installer (Inno Setup 6).

#ifndef MyAppVersion
  #define MyAppVersion "0.9.0"
#endif
; Pre-release label such as "alpha"; empty for a final release.
#ifndef MyAppVersionSuffix
  #define MyAppVersionSuffix ""
#endif
#if MyAppVersionSuffix != ""
  #define MyAppVersionFull MyAppVersion + "-" + MyAppVersionSuffix
#else
  #define MyAppVersionFull MyAppVersion
#endif

#define MyAppName "GitEase"
#define MyAppExeName "GitEase.exe"
#define PackageDir "..\dist\GitEase-Release"

[Setup]
AppId={{A7C3E1B4-6D28-4F0A-9C55-2B8E4D7A1F63}
AppName={#MyAppName}
AppVersion={#MyAppVersionFull}
AppVerName={#MyAppName} {#MyAppVersionFull}
AppPublisher=GitEase Team
AppComments=A powerful Git GUI client
VersionInfoVersion={#MyAppVersion}.0
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
OutputDir=..\dist\installer
OutputBaseFilename=GitEase-{#MyAppVersionFull}-Setup
SetupIconFile=..\Res\Images\Logo.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
CloseApplications=yes
RestartApplications=no

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#PackageDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "shell-icons\*.ico"; DestDir: "{app}\shell-icons"; Flags: ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

; Explorer right-click menu: a "GitEase" submenu on a folder and on the background of an open
; folder, with Open Repository, Commit, Initialize Git Repository and the stash items.
; Per-user (HKCU), so it needs no admin rights. %V is the folder in both places.
; Open/Commit/Initialize use the GitEase that is already running (a new repository is added
; next to the others); see SingleInstance.cpp.
; The stash items (--stash=<action>) never open the main window; see ExplorerStashSession.qml.
; "Stash Changes..." and "Stash List..." show the app's create-stash form and stash list in a
; window of their own; "Stash Pop" and "Stash Apply" run on the latest stash and show the
; result. Dropping a stash is done in "Stash List...", where it asks first.
; Each submenu is a self-contained nested "shell" key (empty SubCommands) rather than the
; HKLM-only CommandStore. Only the GitEaseMenu key is removed on uninstall (uninsdeletekey),
; never Directory\shell itself. The flags are the ones ShellController.qml reads.
; deletekey clears a GitEaseMenu key left by an older version before it is written again, so
; items that a newer version no longer has do not stay in the menu after an upgrade.
; Every item has an icon (installer\shell-icons\*.ico, plain assets like Res\Images\Logo.ico;
; Explorer cannot read the app's Font Awesome glyphs), which also lines the item text up.
; CommandFlags $20 draws a separator line above an item.
; Windows 11 lists these under "Show more options".
[Registry]
; Folder
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu"; ValueType: string; ValueName: "MUIVerb"; ValueData: "GitEase"; Flags: deletekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\{#MyAppExeName}"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu"; ValueType: string; ValueName: "SubCommands"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\01open"; ValueType: string; ValueName: "MUIVerb"; ValueData: "Open Repository"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\01open"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\shell-icons\open.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\01open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""--path=%V"""
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\02commit"; ValueType: string; ValueName: "MUIVerb"; ValueData: "Commit"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\02commit"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\shell-icons\commit.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\02commit\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""--page=committing"" ""--path=%V"""
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\03init"; ValueType: string; ValueName: "MUIVerb"; ValueData: "Initialize Git Repository"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\03init"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\shell-icons\init.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\03init"; ValueType: dword; ValueName: "CommandFlags"; ValueData: $20
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\03init\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""--init"" ""--path=%V"""
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\04stashChanges"; ValueType: string; ValueName: "MUIVerb"; ValueData: "Stash Changes..."
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\04stashChanges"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\shell-icons\create.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\04stashChanges"; ValueType: dword; ValueName: "CommandFlags"; ValueData: $20
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\04stashChanges\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""--stash=create"" ""--path=%V"""
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\05stashPop"; ValueType: string; ValueName: "MUIVerb"; ValueData: "Stash Pop"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\05stashPop"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\shell-icons\pop.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\05stashPop\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""--stash=pop"" ""--path=%V"""
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\06stashApply"; ValueType: string; ValueName: "MUIVerb"; ValueData: "Stash Apply"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\06stashApply"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\shell-icons\apply.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\06stashApply\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""--stash=apply"" ""--path=%V"""
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\07stashList"; ValueType: string; ValueName: "MUIVerb"; ValueData: "Stash List..."
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\07stashList"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\shell-icons\list.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\shell\GitEaseMenu\shell\07stashList\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""--stash=list"" ""--path=%V"""

; Folder background
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu"; ValueType: string; ValueName: "MUIVerb"; ValueData: "GitEase"; Flags: deletekey uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\{#MyAppExeName}"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu"; ValueType: string; ValueName: "SubCommands"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\01open"; ValueType: string; ValueName: "MUIVerb"; ValueData: "Open Repository"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\01open"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\shell-icons\open.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\01open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""--path=%V"""
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\02commit"; ValueType: string; ValueName: "MUIVerb"; ValueData: "Commit"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\02commit"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\shell-icons\commit.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\02commit\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""--page=committing"" ""--path=%V"""
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\03init"; ValueType: string; ValueName: "MUIVerb"; ValueData: "Initialize Git Repository"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\03init"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\shell-icons\init.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\03init"; ValueType: dword; ValueName: "CommandFlags"; ValueData: $20
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\03init\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""--init"" ""--path=%V"""
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\04stashChanges"; ValueType: string; ValueName: "MUIVerb"; ValueData: "Stash Changes..."
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\04stashChanges"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\shell-icons\create.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\04stashChanges"; ValueType: dword; ValueName: "CommandFlags"; ValueData: $20
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\04stashChanges\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""--stash=create"" ""--path=%V"""
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\05stashPop"; ValueType: string; ValueName: "MUIVerb"; ValueData: "Stash Pop"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\05stashPop"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\shell-icons\pop.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\05stashPop\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""--stash=pop"" ""--path=%V"""
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\06stashApply"; ValueType: string; ValueName: "MUIVerb"; ValueData: "Stash Apply"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\06stashApply"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\shell-icons\apply.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\06stashApply\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""--stash=apply"" ""--path=%V"""
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\07stashList"; ValueType: string; ValueName: "MUIVerb"; ValueData: "Stash List..."
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\07stashList"; ValueType: string; ValueName: "Icon"; ValueData: "{app}\shell-icons\list.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\GitEaseMenu\shell\07stashList\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" ""--stash=list"" ""--path=%V"""

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent
