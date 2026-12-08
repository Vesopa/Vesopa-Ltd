; One Inno Setup script for every Vesopa Windows app (2026-10-05).
;
; "I think exe with a private link for time being will be good. That allows
; us to control what versions people are on." (Nicki Tidbell)
;
; tool/build-installers.ps1 compiles it once per app with /D defines:
;   AppKey      till | kitchen | display | express | loyalty
;   AppName     what Windows shows ("Vesopa EPOS")
;   AppVersion  1.14.2
;   AppGuid     fixed per app; NEVER change one, or Windows treats the next
;               installer as a different program and a till gets two copies
;   ExeName     vesopa_epos.exe
;   SourceDir   the Flutter build (build\windows\x64\runner\Release)
;   OutputDir, OutputBase, IconFile
;   Scheme1, Scheme2  link schemes the Store copy registers in its manifest
;
; WHY PER USER. Installed under %LOCALAPPDATA%\Programs\Vesopa, with no
; administrator prompt, so the app can update itself silently when its venue
; is moved to another version (admin.vesopa.com Versions). A per-machine
; install would need an administrator at the till for every update.
;
; UP AND DOWN ARE THE SAME. Running any version's installer over another
; replaces the program and keeps the app's data (it lives in AppData, not in
; the program folder), which is how a venue is moved back.
;
; Silent, as the app runs it:  Setup.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /RELAUNCH=1

#ifndef AppKey
  #error Run tool\build-installers.ps1, which passes the defines.
#endif

[Setup]
AppId={{{#AppGuid}}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=Vesopa Software Ltd
AppPublisherURL=https://www.vesopaepos.com
AppSupportURL=https://www.vesopaepos.com
VersionInfoVersion={#AppVersion}
VersionInfoCompany=Vesopa Software Ltd
VersionInfoProductName={#AppName}
DefaultDirName={autopf}\Vesopa\{#AppName}
DefaultGroupName=Vesopa
DisableProgramGroupPage=yes
DisableDirPage=yes
DisableReadyPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBase}
SetupIconFile={#IconFile}
UninstallDisplayIcon={app}\{#ExeName}
UninstallDisplayName={#AppName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; Close the running app (Restart Manager) rather than fail on a locked file.
CloseApplications=force
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

; No [InstallDelete] of the program's DLLs or data any more (2026-11-07). They
; were deleted first so a version moved back kept nothing of the newer one; but
; a DLL deleted and then not written (the old till still closing, a virus
; scanner holding the new file) left a till that could not start at all, as at
; Pontardawe RFC with screen_retriever_windows_plugin.dll. Every file is now
; overwritten in place (ignoreversion): one that cannot be written stops the
; install and the old program stays whole. A newer DLL left beside an older
; version is never loaded, so nothing is lost by keeping it.

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
#ifdef VcRedist
; Microsoft's Visual C++ runtime installer, run before anything is copied when
; a person installs on a PC without it (PrepareToInstall). The runtime's DLLs
; are also beside the program, so the app starts either way.
Source: "{#VcRedist}"; DestName: "vc_redist.x64.exe"; Flags: dontcopy
#endif

[Icons]
#if FileExists(AddBackslash(SourceDir) + "vesopa_start.exe")
; The till starts through its launcher, which repairs it if a file is missing.
Name: "{group}\{#AppName}"; Filename: "{app}\vesopa_start.exe"; IconFilename: "{app}\{#ExeName}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\vesopa_start.exe"; IconFilename: "{app}\{#ExeName}"; Tasks: desktopicon
#else
Name: "{group}\{#AppName}"; Filename: "{app}\{#ExeName}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#ExeName}"; Tasks: desktopicon
#endif

[Registry]
; The links the Store copy registers through its manifest (pubspec
; protocol_activation), registered for this user instead. Per user, so no
; administrator is needed, and removed on uninstall.
#ifdef Scheme1
Root: HKCU; Subkey: "Software\Classes\{#Scheme1}"; ValueType: string; ValueData: "URL:{#AppName}"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\{#Scheme1}"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\{#Scheme1}\shell\open\command"; ValueType: string; ValueData: """{app}\{#ExeName}"" ""%1"""
#endif
#ifdef Scheme2
Root: HKCU; Subkey: "Software\Classes\{#Scheme2}"; ValueType: string; ValueData: "URL:{#AppName}"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\{#Scheme2}"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\{#Scheme2}\shell\open\command"; ValueType: string; ValueData: """{app}\{#ExeName}"" ""%1"""
#endif

[Run]
; Offered on the last page when a person runs the installer.
Filename: "{app}\{#ExeName}"; Description: "{cm:LaunchProgram,{#AppName}}"; Flags: nowait postinstall skipifsilent
; When the app updated itself, start it again.
Filename: "{app}\{#ExeName}"; Flags: nowait; Check: Relaunch
#if AppKey == "till"
; The venue's local link (2026-10-27): the other tills, kitchen screens and
; customer displays connect to this till on TCP 47821 and find it on UDP 47820.
; Only when the rule is missing and a person is running the installer: Windows
; asks for the administrator once, and a silent self-update never does. A till
; installed without it shows an Allow button in Settings > Local network.
Filename: "{cmd}"; Parameters: "/c netsh advfirewall firewall delete rule name=""Vesopa local link"" >nul 2>&1 & netsh advfirewall firewall add rule name=""Vesopa local link"" dir=in action=allow protocol=TCP localport=47821 profile=any & netsh advfirewall firewall add rule name=""Vesopa local link"" dir=in action=allow protocol=UDP localport=47820 profile=any"; Verb: runas; Flags: shellexec runhidden waituntilterminated skipifsilent; StatusMsg: "Letting the venue's other devices reach this till..."; Check: NeedsLanRule
; Phones printing to this till (printing/ipp_server.dart): TCP 8631, and UDP 5353 for finding it.
Filename: "{cmd}"; Parameters: "/c netsh advfirewall firewall delete rule name=""Vesopa printing"" >nul 2>&1 & netsh advfirewall firewall add rule name=""Vesopa printing"" dir=in action=allow protocol=TCP localport=8631 profile=private,domain & netsh advfirewall firewall add rule name=""Vesopa printing"" dir=in action=allow protocol=UDP localport=5353 profile=private,domain"; Flags: runhidden runascurrentuser; Check: NeedsPrintRule
#endif

[UninstallDelete]
Type: files; Name: "{app}\vesopa-install.txt"

[Code]
#ifdef VcRedist
// Whether Windows has the Visual C++ 2015-2022 x64 runtime installed.
function VcRuntimeInstalled: Boolean;
var
  Installed: Cardinal;
begin
  Result := RegQueryDWordValue(HKLM64, 'SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64', 'Installed', Installed) and (Installed = 1);
end;

// The runtime first, then the app (2026-11-30, a till that stopped at
// "VCRUNTIME140_1.dll was not found" and could only be freed by a restart).
// Only when a person runs the installer: a silent self-update never asks for
// an administrator, and needs nothing here because the DLLs travel with the
// program. Quiet (no window of its own), never a reboot, and whatever it
// answers (declined, failed) the install carries on.
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Code: Integer;
begin
  Result := '';
  if WizardSilent or VcRuntimeInstalled then Exit;
  try
    ExtractTemporaryFile('vc_redist.x64.exe');
    ShellExec('runas', ExpandConstant('{tmp}\vc_redist.x64.exe'), '/install /quiet /norestart', '',
      SW_HIDE, ewWaitUntilTerminated, Code);
  except
    // Nothing here may stop the app installing.
  end;
end;
#endif

function Relaunch: Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:RELAUNCH|0}') = '1');
end;

// Whether the local link's firewall rule is missing (see [Run]).
function NeedsLanRule: Boolean;
var
  Code: Integer;
begin
  if not Exec(ExpandConstant('{sys}\netsh.exe'), 'advfirewall firewall show rule name="Vesopa local link"', '', SW_HIDE, ewWaitUntilTerminated, Code) then
    Result := True
  else
    Result := Code <> 0;
end;

// Whether the phones' firewall rule is missing (see [Run]).
function NeedsPrintRule: Boolean;
var
  Code: Integer;
begin
  if WizardSilent then
    Result := False
  else if not Exec(ExpandConstant('{sys}\netsh.exe'), 'advfirewall firewall show rule name="Vesopa printing"', '', SW_HIDE, ewWaitUntilTerminated, Code) then
    Result := True
  else
    Result := Code <> 0;
end;

// The app reads this to know it came from our installer (so it may update
// itself; a Store copy never does) and which version it really is
// (lib/data/app_update.dart).
//
// It also keeps a copy of this installer on the computer (2026-11-07), so the
// till's launcher (vesopa_start.exe) can put every file back without a
// download if one ever goes missing.
procedure CurStepChanged(CurStep: TSetupStep);
var
  Dir: String;
begin
  if CurStep = ssPostInstall then
  begin
    SaveStringToFile(ExpandConstant('{app}\vesopa-install.txt'), '{#AppVersion}', False);
    Dir := ExpandConstant('{localappdata}\Vesopa\Repair\{#AppKey}');
    ForceDirectories(Dir);
    if CompareText(ExpandConstant('{srcexe}'), Dir + '\setup.exe') <> 0 then
      FileCopy(ExpandConstant('{srcexe}'), Dir + '\setup.exe', False);
    DeleteFile(Dir + '\repair-tried.txt');
  end;
end;
