; =====================================================================
; Lodestone Inno Setup Script
; =====================================================================
; Builds a lightweight, per-user Windows installer.
; Requires NO administrative privileges (installs to %LocalAppData%\Programs).

#define MyAppName "Lodestone"
#ifndef MyAppVersion
#define MyAppVersion "1.2.0"
#endif
#ifndef MyAppFileVersion
#define MyAppFileVersion "1.2.0.0"
#endif
#define MyAppPublisher "Lodestone"
#define MyAppExeName "Lodestone.exe"
#define MyAppPckName "Lodestone.pck"

[Setup]
AppId={{D37E880B-30C5-4A3C-926B-952F372E9A68}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={localappdata}\Programs\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=..\dist
OutputBaseFilename=Lodestone_Setup_v{#MyAppVersion}
Compression=lzma2/ultra64
SolidCompression=yes
WizardStyle=modern
SetupIconFile=icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}
CloseApplications=yes
RestartApplications=no
VersionInfoVersion={#MyAppFileVersion}
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription={#MyAppName} Setup
VersionInfoTextVersion={#MyAppVersion}
VersionInfoCopyright=Copyright (C) 2026 {#MyAppPublisher}
VersionInfoProductName={#MyAppName}
VersionInfoProductVersion={#MyAppVersion}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
; Base executable and initial resource pack
Source: "..\client\.export\Build.exe"; DestDir: "{app}"; DestName: "{#MyAppExeName}"; Flags: ignoreversion
Source: "..\client\.export\Build.pck"; DestDir: "{app}"; DestName: "{#MyAppPckName}"; Flags: ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{group}\{cm:UninstallProgram,{#MyAppName}}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; Flags: nowait postinstall skipifsilent

[Code]
procedure CleanUpdaterArtifacts(UserDataPath: String);
begin
  DeleteFile(UserDataPath + '\update.pck');
  DeleteFile(UserDataPath + '\update_staged.pck');
  DeleteFile(UserDataPath + '\update_meta.json');
  DeleteFile(UserDataPath + '\update.pck.tmp');
  DeleteFile(UserDataPath + '\update_meta.json.tmp');
  DeleteFile(UserDataPath + '\replace_base_pck.cmd');
  DeleteFile(UserDataPath + '\replace_base_pck.log');
end;

// Clean up any obsolete user:// cached updater artifacts from prior versions on fresh/major install
procedure CurStepChanged(CurStep: TSetupStep);
var
  AppDir: String;
begin
  if CurStep = ssPostInstall then
  begin
    CleanUpdaterArtifacts(ExpandConstant('{userappdata}\Godot\app_userdata\Lodestone'));
    CleanUpdaterArtifacts(ExpandConstant('{userappdata}\Godot\app_userdata\Wayfinder'));
    AppDir := ExpandConstant('{app}');
    DeleteFile(AppDir + '\Lodestone.pck.update');
    DeleteFile(AppDir + '\Wayfinder.pck.update');
  end;
end;
