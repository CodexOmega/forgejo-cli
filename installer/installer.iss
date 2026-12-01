; Inno Setup script for Forgejo CLI (Windows x86_64).
;
; Build:
;   iscc installer\installer.iss
;
; Expected layout before compiling:
;   target\release\forgejo-cli.exe
;   completions\forgejo-cli.ps1
;   icons\forgejo-cli.ico, icons\wizard-large.png, icons\wizard-small.png
;   WINDOWS.md
;   LICENSE-APACHE, LICENSE-MIT
;
; Silent install:
;   forgejo-cli-<ver>-windows-x86_64-setup.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART

#ifndef AppVersion
  #define AppVersion "0.7.0"
#endif

#define AppName "Forgejo CLI"
#define AppPublisher "Forgejo CLI contributors"
#define AppURL "https://codeberg.org/forgejo-contrib/forgejo-cli"
#define ExeName "forgejo-cli.exe"
#define AliasName "fj.exe"
#define IconFile "..\icons\forgejo-cli.ico"
#define WizardImage "..\icons\wizard-large.png"
#define WizardSmallImage "..\icons\wizard-small.png"

[Setup]
AppId={{6F0F3C1E-7B2A-4C55-9A3E-2D9B1F4C8E11}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
AppPublisherURL={#AppURL}
AppSupportURL={#AppURL}/issues
AppUpdatesURL={#AppURL}/releases
DefaultDirName={autopf}\Forgejo CLI
DefaultGroupName=Forgejo CLI
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename=forgejo-cli-{#AppVersion}-windows-x86_64-setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
WizardImageFile={#WizardImage}
WizardSmallImageFile={#WizardSmallImage}
SetupIconFile={#IconFile}
ChangesEnvironment=yes
CloseApplications=yes
RestartApplications=no
UninstallDisplayIcon={app}\{#ExeName}
LicenseFile=..\LICENSE-MIT
VersionInfoVersion={#AppVersion}.0
VersionInfoCompany={#AppPublisher}
VersionInfoDescription={#AppName} installer
VersionInfoProductName={#AppName}
VersionInfoProductVersion={#AppVersion}

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "addtopath"; Description: "Add Forgejo CLI to the system PATH"; GroupDescription: "Integration:"; Flags: checkedonce

[Files]
Source: "..\target\release\{#ExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE-APACHE"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\LICENSE-MIT"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\WINDOWS.md"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\completions\forgejo-cli.ps1"; DestDir: "{app}\completions"; Flags: ignoreversion

[Icons]
; forgejo-cli is a console program: launching it directly from a shortcut opens
; a console, prints --help, and exits before it can be read. Run it through the
; command interpreter with /k so the window stays open.
Name: "{group}\Forgejo CLI Help"; Filename: "{cmd}"; Parameters: "/k """"{app}\{#ExeName}"" --help"""; WorkingDir: "{app}"; IconFilename: "{app}\{#ExeName}"
Name: "{group}\Forgejo CLI on the web"; Filename: "{#AppURL}"
Name: "{group}\Uninstall Forgejo CLI"; Filename: "{uninstallexe}"

[Run]
Filename: "{cmd}"; Parameters: "/k """"{app}\{#ExeName}"" --help"""; Description: "Show Forgejo CLI help"; Flags: postinstall nowait skipifsilent

[UninstallDelete]
Type: files; Name: "{app}\{#AliasName}"
Type: filesandordirs; Name: "{app}\completions"

[Code]
const
  EnvironmentKey = 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment';

function CreateHardLinkW(lpFileName, lpExistingFileName: String;
  lpSecurityAttributes: Cardinal): Boolean;
  external 'CreateHardLinkW@kernel32.dll stdcall';

{ Inno expands REG_EXPAND_SZ on read; we always write back as REG_EXPAND_SZ. }
function ReadPath(): String;
begin
  if not RegQueryStringValue(HKLM, EnvironmentKey, 'Path', Result) then
    Result := '';
end;

function PathContains(Path, Entry: String): Boolean;
begin
  Result := Pos(';' + Uppercase(Entry) + ';',
    ';' + Uppercase(Path) + ';') > 0;
end;

function AddToPath(Entry: String): Boolean;
var
  Path: String;
begin
  Path := ReadPath();
  if PathContains(Path, Entry) then
  begin
    Result := True;
    Exit;
  end;

  if (Path <> '') and (Path[Length(Path)] <> ';') then
    Path := Path + ';';
  Path := Path + Entry;

  Result := RegWriteExpandStringValue(HKLM, EnvironmentKey, 'Path', Path);
end;

function RemoveFromPath(Entry: String): Boolean;
var
  Path: String;
  Padded: String;
  P: Integer;
begin
  Path := ReadPath();
  if not PathContains(Path, Entry) then
  begin
    Result := False;
    Exit;
  end;

  Padded := ';' + Path + ';';
  P := Pos(';' + Uppercase(Entry) + ';', Uppercase(Padded));
  if P = 0 then
  begin
    Result := False;
    Exit;
  end;

  { Remove the entry plus the separator that follows it. }
  Delete(Padded, P + 1, Length(Entry) + 1);

  if Length(Padded) <= 2 then
    Path := ''
  else
    Path := Copy(Padded, 2, Length(Padded) - 2);

  Result := RegWriteExpandStringValue(HKLM, EnvironmentKey, 'Path', Path);
end;

procedure CreateAlias();
var
  Target: String;
  Link: String;
begin
  Target := ExpandConstant('{app}\{#ExeName}');
  Link := ExpandConstant('{app}\{#AliasName}');

  if FileExists(Link) then
    DeleteFile(Link);

  if not CreateHardLinkW(Link, Target, 0) then
  begin
    { Non-NTFS volumes and some network shares cannot hold hardlinks. }
    if not CopyFile(Target, Link, False) then
      MsgBox('Could not create the "fj" alias. Use "forgejo-cli" instead.',
        mbInformation, MB_OK);
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
  begin
    CreateAlias();
    if WizardIsTaskSelected('addtopath') then
    begin
      if not AddToPath(ExpandConstant('{app}')) then
        MsgBox('Could not add Forgejo CLI to the system PATH. Add it manually:'
          + #13#10 + ExpandConstant('{app}'), mbError, MB_OK);
    end;
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then
    RemoveFromPath(ExpandConstant('{app}'));
end;
