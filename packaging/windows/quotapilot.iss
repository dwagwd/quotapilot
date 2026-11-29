; QuotaPilot per-user installer (Inno Setup 6, https://jrsoftware.org/isinfo.php; free).
; Built by .github/workflows/release.yml:
;   ISCC /DAppVersion=<VERSION> /DSourceDir=<layout> /DOutputDir=<folder> packaging\windows\quotapilot.iss
; <layout> holds QuotaPilot.exe (tray), LICENSE and the notices at the top and the command-line tool with its DLLs in cli\
; (the tray and quotapilot.exe could not share a folder: Windows file names are case-insensitive).
; No administrator rights: everything goes under %LOCALAPPDATA%\Programs\QuotaPilot and HKCU.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef SourceDir
  #error SourceDir must point at the staged layout (QuotaPilot.exe, cli\, notices)
#endif
#ifndef OutputDir
  #define OutputDir "."
#endif

[Setup]
; Keep this GUID in step with Sources/UsageCore/Uninstall.swift (DefaultUninstallSystem.uninstallKey); scripts/check-release.py compares them.
AppId={{6F1D2C7A-3B9E-4C58-A5D1-7E4B2F90C3A8}
AppName=QuotaPilot
AppVersion={#AppVersion}
AppPublisher=QuotaPilot project
AppPublisherURL=https://github.com/dwagwd/quotapilot
AppSupportURL=https://github.com/dwagwd/quotapilot/issues
AppUpdatesURL=https://github.com/dwagwd/quotapilot/releases
DefaultDirName={localappdata}\Programs\QuotaPilot
DefaultGroupName=QuotaPilot
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
OutputDir={#OutputDir}
OutputBaseFilename=QuotaPilot-Setup-x64
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
LicenseFile={#SourceDir}\LICENSE
UninstallDisplayName=QuotaPilot
UninstallDisplayIcon={app}\QuotaPilot.exe
VersionInfoVersion={#AppVersion}
VersionInfoProductName=QuotaPilot
VersionInfoDescription=QuotaPilot installer
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"
Name: "startup"; Description: "Start QuotaPilot when I sign in to Windows"; Flags: unchecked

[Files]
Source: "{#SourceDir}\QuotaPilot.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\*.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\cli\*"; DestDir: "{app}\cli"; Flags: ignoreversion recursesubdirs

[Icons]
; Start menu entry (so Windows search finds "QuotaPilot") and the optional desktop shortcut; both are removed by the uninstaller.
Name: "{autoprograms}\QuotaPilot"; Filename: "{app}\QuotaPilot.exe"
Name: "{autodesktop}\QuotaPilot"; Filename: "{app}\QuotaPilot.exe"; Tasks: desktopicon

[Registry]
; The same value the tray's own "Start with Windows" switch writes, so the switch shows it as on.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "QuotaPilot"; \
    ValueData: """{app}\QuotaPilot.exe"""; Tasks: startup; Flags: uninsdeletevalue

[Run]
; Offered at the end of setup; skipifsilent keeps a /VERYSILENT install (the clean-install check) from leaving a process behind.
Filename: "{app}\QuotaPilot.exe"; Description: "Start QuotaPilot"; Flags: nowait postinstall skipifsilent

[Code]
// Uninstall: first the command-line tool removes everything QuotaPilot created outside this folder (settings, history,
// the start-with-Windows value, and the changes it made to Claude Code, Codex and Antigravity), then Inno Setup removes the files.
// If the tool fails, nothing is removed (silent run) or you are asked (normal run), so cli\quotapilot.exe stays available to finish the job.
// "unins000.exe /KEEPDATA" keeps settings and history (windows-clean-test.yml checks that it survives the uninstaller's relaunch).
function KeepData: Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if CompareText(ParamStr(I), '/KEEPDATA') = 0 then
      Result := True;
end;

function InitializeUninstall: Boolean;
var
  Cli, Args: String;
  ResultCode: Integer;
  Ran: Boolean;
begin
  Result := True;
  // The tray must not run (it would write its settings again) and must not hold its files.
  Exec(ExpandConstant('{sys}\taskkill.exe'), '/F /IM QuotaPilot.exe', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Cli := ExpandConstant('{app}\cli\quotapilot.exe');
  if not FileExists(Cli) then
    Exit;
  Args := 'uninstall --yes';
  if KeepData then
    Args := Args + ' --keep-data';
  Ran := Exec(Cli, Args, '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Log('quotapilot ' + Args + ' -> started=' + IntToStr(Ord(Ran)) + ' exit=' + IntToStr(ResultCode));
  if (not Ran) or (ResultCode <> 0) then
  begin
    if UninstallSilent then
      Result := False
    else
      Result := MsgBox('QuotaPilot could not remove everything it set up (exit code ' + IntToStr(ResultCode) + ').' + #13#10 + #13#10 +
        'Choose No to stop here: nothing else is removed, and you can run' + #13#10 + Cli + ' uninstall' + #13#10 +
        'to see what is left and finish. Choose Yes to remove the program files anyway.',
        mbError, MB_YESNO or MB_DEFBUTTON2) = IDYES;
  end;
end;
