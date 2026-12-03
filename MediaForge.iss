#define AppName "MediaForge"
#define AppVersion "2.5.0"
#define AppUserModelID "Whitepumpkin24.MediaForge"
#define Publisher "Whitepumpkin24"

; 01 | Installer configuration
[Setup]
AppId={{0B8C405C-C7AD-4AB2-B532-F77B61D88023}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher={#Publisher}
DefaultDirName={localappdata}\Programs\MediaForge
DefaultGroupName={#AppName}
PrivilegesRequired=lowest
OutputDir=Installer
OutputBaseFilename=MediaForge-Setup-{#AppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayName={#AppName}
SetupIconFile=MediaForge.ico
UninstallDisplayIcon={app}\MediaForge.ico
LicenseFile=Agreement.txt
VersionInfoCompany={#Publisher}
VersionInfoDescription=MediaForge Setup

; 02 | Files and bundled compression/conversion dependencies
[Files]
Source: "MediaForge.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "Compression.psm1"; DestDir: "{app}"; Flags: ignoreversion
Source: "CompletionDialog.psm1"; DestDir: "{app}"; Flags: ignoreversion
Source: "ImageConverter.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "VectorInput.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "VectorTrace.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "VectorPreview.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "Updater.psm1"; DestDir: "{app}"; Flags: ignoreversion
Source: "LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "MediaForge.vbs"; DestDir: "{app}"; Flags: ignoreversion
Source: "MediaForge.bat"; DestDir: "{app}"; Flags: ignoreversion
Source: "README.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "Agreement.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "THIRD-PARTY-NOTICES.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "THIRD-PARTY-BUILD-INFO.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "MediaForge.ico"; DestDir: "{app}"; Flags: ignoreversion
Source: "tools\ffmpeg.exe"; DestDir: "{app}\tools"; Flags: ignoreversion
Source: "tools\ffprobe.exe"; DestDir: "{app}\tools"; Flags: ignoreversion
Source: "tools\LICENSE-FFmpeg.txt"; DestDir: "{app}\tools"; Flags: ignoreversion
Source: "tools\README.txt"; DestDir: "{app}\tools"; Flags: ignoreversion
Source: "tools\imagemagick\magick.exe"; DestDir: "{app}\tools\imagemagick"; Flags: ignoreversion
Source: "tools\imagemagick\*.xml"; DestDir: "{app}\tools\imagemagick"; Flags: ignoreversion
Source: "tools\imagemagick\*.icc"; DestDir: "{app}\tools\imagemagick"; Flags: ignoreversion
Source: "tools\imagemagick\LICENSE.txt"; DestDir: "{app}\tools\imagemagick"; Flags: ignoreversion
Source: "tools\imagemagick\NOTICE.txt"; DestDir: "{app}\tools\imagemagick"; Flags: ignoreversion
Source: "tools\caesium\caesiumclt.exe"; DestDir: "{app}\tools\caesium"; Flags: ignoreversion
Source: "tools\caesium\LICENSE.md"; DestDir: "{app}\tools\caesium"; Flags: ignoreversion
Source: "tools\caesium\README.md"; DestDir: "{app}\tools\caesium"; Flags: ignoreversion
Source: "tools\vtracer\vtracer.exe"; DestDir: "{app}\tools\vtracer"; Flags: ignoreversion
Source: "tools\vtracer\LICENSE.txt"; DestDir: "{app}\tools\vtracer"; Flags: ignoreversion
Source: "tools\vtracer\README.md"; DestDir: "{app}\tools\vtracer"; Flags: ignoreversion
Source: "tools\source\*"; DestDir: "{app}\tools\source"; Flags: ignoreversion recursesubdirs createallsubdirs skipifsourcedoesntexist
Source: "tools\licenses\*"; DestDir: "{app}\tools\licenses"; Flags: ignoreversion recursesubdirs createallsubdirs skipifsourcedoesntexist

; 03 | Shortcuts and optional launch
[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked
[Icons]
Name: "{group}\MediaForge"; Filename: "{sys}\wscript.exe"; Parameters: """{app}\MediaForge.vbs"""; WorkingDir: "{app}"; IconFilename: "{app}\MediaForge.ico"; AppUserModelID: "{#AppUserModelID}"
Name: "{userdesktop}\MediaForge"; Filename: "{sys}\wscript.exe"; Parameters: """{app}\MediaForge.vbs"""; WorkingDir: "{app}"; IconFilename: "{app}\MediaForge.ico"; AppUserModelID: "{#AppUserModelID}"; Tasks: desktopicon
Name: "{group}\Third-party notices"; Filename: "{app}\THIRD-PARTY-NOTICES.txt"
[Run]
Filename: "{sys}\wscript.exe"; Parameters: """{app}\MediaForge.vbs"""; Description: "Launch MediaForge"; WorkingDir: "{app}"; Flags: nowait postinstall skipifsilent; Check: CanLaunchMediaForge

; 04 | Optional PowerShell execution policy confirmation
[Code]
function PowerShellExe: String;
begin
  Result := ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe');
end;

function ReadPolicy(var Code: Integer): Boolean;
var
  Params: String;
begin
  Params := '-NoProfile -NonInteractive -Command "' +
    '$ErrorActionPreference = ''Stop''; $p = Get-ExecutionPolicy; ' +
    'if ($p -in @(''RemoteSigned'',''Unrestricted'',''Bypass'')) { exit 0 }; ' +
    'if ((Get-ExecutionPolicy -Scope MachinePolicy) -ne ''Undefined'' -or ' +
    '(Get-ExecutionPolicy -Scope UserPolicy) -ne ''Undefined'' -or ' +
    '(Get-ExecutionPolicy -Scope Process) -ne ''Undefined'') { exit 11 }; ' +
    'if ((Get-ExecutionPolicy -Scope LocalMachine) -in @(''Restricted'',''AllSigned'')) { exit 11 }; ' +
    'if ($p -eq ''Restricted'') { exit 10 }; exit 11"';
  Result := Exec(PowerShellExe, Params, '', SW_HIDE, ewWaitUntilTerminated, Code);
end;

function CanLaunchMediaForge: Boolean;
var
  Code: Integer;
begin
  Code := -1;
  Result := ReadPolicy(Code) and (Code = 0);
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Code, ChangeCode: Integer;
  Params: String;
begin
  Result := '';
  if WizardSilent then Exit;
  if not ReadPolicy(Code) then
  begin
    MsgBox('Setup could not check PowerShell policy. Installation can continue, but MediaForge may require administrator support to launch.', mbInformation, MB_OK);
    Exit;
  end;
  if Code = 0 then Exit;
  if Code <> 10 then
  begin
    MsgBox('PowerShell is restricted by an existing policy. Setup will not change it. You may install MediaForge, but contact your administrator about running the script.', mbInformation, MB_OK);
    Exit;
  end;
  if MsgBox('MediaForge requires permission to run its local PowerShell script.' + #13#10#13#10 +
    'Would you like to set your current user execution policy to RemoteSigned?' + #13#10 +
    'This applies to PowerShell scripts for your Windows account, persists after setup, and does not change other users or managed policies.' + #13#10#13#10 +
    'Choose No to keep your current settings.', mbConfirmation, MB_YESNO or MB_DEFBUTTON2) <> IDYES then Exit;
  Params := '-NoProfile -NonInteractive -Command "' +
    '$ErrorActionPreference = ''Stop''; ' +
    'if ((Get-ExecutionPolicy -Scope MachinePolicy) -ne ''Undefined'' -or ' +
    '(Get-ExecutionPolicy -Scope UserPolicy) -ne ''Undefined'' -or ' +
    '(Get-ExecutionPolicy -Scope Process) -ne ''Undefined'' -or ' +
    '(Get-ExecutionPolicy -Scope LocalMachine) -in @(''Restricted'',''AllSigned'') -or ' +
    '(Get-ExecutionPolicy) -ne ''Restricted'') { exit 11 }; ' +
    'Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned -Force; ' +
    'if ((Get-ExecutionPolicy) -eq ''RemoteSigned'') { exit 0 }; exit 12"';
  if Exec(PowerShellExe, Params, '', SW_HIDE, ewWaitUntilTerminated, ChangeCode) and (ChangeCode = 0) then
    MsgBox('PowerShell policy was updated for your Windows account.', mbInformation, MB_OK)
  else
    MsgBox('PowerShell policy could not be changed or an existing restriction was detected. Setup will continue without overriding it.', mbInformation, MB_OK);
end;
