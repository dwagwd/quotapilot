; QuotaPilot per-user installer (Inno Setup 6, https://jrsoftware.org/isinfo.php; free).
; Built by .github/workflows/release.yml:
;   ISCC /DAppVersion=<VERSION> /DSourceDir=<layout> /DOutputDir=<folder> packaging\windows\quotapilot.iss
; <layout> holds QuotaPilot.exe (tray), LICENSE and the notices at the top and the command-line tool with its DLLs in cli\
; (the tray and quotapilot.exe could not share a folder: Windows file names are case-insensitive).
; No administrator rights: everything goes under %LOCALAPPDATA%\Programs\QuotaPilot and HKCU.

#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif
#ifndef NumericVersion
  ; The version resource needs four numbers; a release candidate (0.9.16-rc.1) uses the numbers of its release.
  #define NumericVersion AppVersion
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
AppName=Coderation
AppVersion={#AppVersion}
AppPublisher=Coderation project
AppPublisherURL=https://github.com/dwagwd/quotapilot
AppSupportURL=https://github.com/dwagwd/quotapilot/issues
AppUpdatesURL=https://github.com/dwagwd/quotapilot/releases
DefaultDirName={localappdata}\Programs\QuotaPilot
DefaultGroupName=Coderation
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
UninstallDisplayName=Coderation
UninstallDisplayIcon={app}\QuotaPilot.exe
VersionInfoVersion={#NumericVersion}
VersionInfoProductName=Coderation
VersionInfoDescription=Coderation installer
CloseApplications=yes
RestartApplications=no
#ifdef QPSign
; Only in signed release builds: release.yml passes /DQPSign and /Sqpsign=<signing command> when the Certum certificate is
; set up (docs/code-signing-policy.md). Inno Setup then signs the setup program and the uninstaller it writes.
SignTool=qpsign
SignedUninstaller=yes
#endif

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"
Name: "startup"; Description: "Start Coderation when I sign in to Windows"; Flags: unchecked

[Files]
Source: "{#SourceDir}\QuotaPilot.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\LICENSE"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\*.txt"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceDir}\cli\*"; DestDir: "{app}\cli"; Flags: ignoreversion recursesubdirs

[Icons]
; Start menu entry (so Windows search finds "Coderation") and the optional desktop shortcut; both are removed by the uninstaller.
Name: "{autoprograms}\Coderation"; Filename: "{app}\QuotaPilot.exe"
Name: "{autodesktop}\Coderation"; Filename: "{app}\QuotaPilot.exe"; Tasks: desktopicon

[Registry]
; The same value the tray's own "Start with Windows" switch writes, so the switch shows it as on.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "QuotaPilot"; \
    ValueData: """{app}\QuotaPilot.exe"""; Tasks: startup; Flags: uninsdeletevalue

[Run]
; Offered at the end of setup; skipifsilent keeps a /VERYSILENT install (the clean-install check) from leaving a process behind.
Filename: "{app}\QuotaPilot.exe"; Description: "Start Coderation"; Flags: nowait postinstall skipifsilent
; An upgrade run silently (the tray's "Update now", or setup run by hand while the tray is open) starts QuotaPilot again, but only when
; it was running before or the caller asked for it with /RELAUNCH=1. A fresh /VERYSILENT install starts nothing.
Filename: "{app}\QuotaPilot.exe"; Flags: nowait skipifnotsilent; Check: RelaunchTray

[Code]
// Upgrade over a running tray. The tray's "Update now" starts this installer with /SILENT /RELAUNCH=1 while QuotaPilot.exe is running (the
// installer file is verified against SHA256SUMS.txt by the tray before it runs). A silent run stops only the tray process of the installed
// copy (matched by its full path, so the command-line tool and other programs called QuotaPilot are left alone) before any file is
// replaced, then [Run] starts it again from the new files. An interactive run keeps Inno Setup's own "close applications" page.
//
// The tray is the process that would report a failure, and it is gone once it has been stopped. So: (1) before it is stopped, the install
// folder must be writable (otherwise setup ends with exit code 1 and the tray, still running, reports it); (2) after it is stopped and
// before any file is replaced, every installed file is test-opened for writing without sharing (nothing is renamed or changed), which fails for a file that is in use or protected (setup then
// stops and the tray is started again from the untouched files); (3) whatever happens after that, DeinitializeSetup starts the tray again
// when it was stopped and no install completed, and writes update-result.txt next to the tray's settings. The tray reads it when it
// starts and shows the failure. A failure in the middle of copying files is rolled back by Inno Setup itself before DeinitializeSetup runs.
var
  TrayWasRunning, TrayStopped, InstallDone: Boolean;
  FailureReason, UpgradedDir: String;

function PsQuote(const S: String): String;
var
  R: String;
begin
  R := S;
  StringChangeEx(R, '''', '''''', True);
  Result := '''' + R + '''';
end;

function InstalledDir: String;
var
  Dir: String;
begin
  // The folder of an earlier install (the uninstall entry's App Path), else the default.
  if not RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{6F1D2C7A-3B9E-4C58-A5D1-7E4B2F90C3A8}_is1', 'Inno Setup: App Path', Dir) then
    Dir := ExpandConstant('{localappdata}\Programs\QuotaPilot');
  Result := RemoveBackslash(Dir);
end;

// Runs "Get-Process QuotaPilot | where Path = <installed exe> | <Tail>" and returns PowerShell's exit code (-1 when it could not run).
function RunTrayQuery(const Tail: String): Integer;
var
  Args: String;
  Code: Integer;
begin
  Args := '-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "Get-Process -Name QuotaPilot -ErrorAction SilentlyContinue | ' +
          'Where-Object { $_.Path -ieq ' + PsQuote(InstalledDir + '\QuotaPilot.exe') + ' } | ' + Tail + '"';
  if not Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'), Args, '', SW_HIDE, ewWaitUntilTerminated, Code) then
    Code := -1;
  Result := Code;
end;

function RelaunchRequested: Boolean;
begin
  Result := TrayWasRunning or (ExpandConstant('{param:RELAUNCH|0}') = '1');
end;

function RelaunchTray: Boolean;
begin
  Result := RelaunchRequested;
end;

function ResultFile: String;
begin
  Result := ExpandConstant('{localappdata}\QuotaPilot\update-result.txt');
end;

procedure WriteResult(const Text: String);
begin
  ForceDirectories(ExtractFileDir(ResultFile));
  if not SaveStringToFile(ResultFile, Text + #13#10, False) then
    Log('could not write ' + ResultFile);
end;

// True when files can be added to the folder of the installed copy (setup has not touched anything yet).
function InstallFolderWritable: Boolean;
var
  Probe: String;
begin
  Result := True;
  if not DirExists(InstalledDir) then
    Exit;
  Probe := InstalledDir + '\.update-probe';
  Result := SaveStringToFile(Probe, 'x', False);
  if Result then
    DeleteFile(Probe)
  else
    Log('the install folder is not writable: ' + InstalledDir);
end;

// Opens every installed file for writing with no sharing, then closes it again, without renaming or changing anything: fails for a file
// that is open in another process or that this user may not replace. (An earlier version renamed each file away and back, which could
// leave the program missing if setup stopped in between.) Retried for a few seconds because a stopped tray lets go of its files a moment late.
function FilesReplaceable(const Dir: String): Boolean;
var
  Attempt, Code: Integer;
  Args: String;
begin
  Args := '-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "$bad = @(Get-ChildItem -LiteralPath ' + PsQuote(Dir) +
          ' -Recurse -File -Force | Where-Object { $_.Name -notlike ''unins*'' } | ForEach-Object { $f = $_.FullName; try { $s = [System.IO.File]::Open($f, ''Open'', ''ReadWrite'', ''None''); $s.Dispose() } catch { $f } }); ' +
          'if ($bad.Count -gt 0) { Write-Output ($bad -join '';''); exit 1 }"';
  Result := False;
  for Attempt := 1 to 20 do
  begin
    if Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'), Args, '', SW_HIDE, ewWaitUntilTerminated, Code) and (Code = 0) then
    begin
      Result := True;
      Exit;
    end;
    Sleep(250);
  end;
  Log('files that cannot be replaced were found in ' + Dir);
end;

function StartTray: Boolean;
var
  Code: Integer;
begin
  Result := FileExists(InstalledDir + '\QuotaPilot.exe') and
            Exec(InstalledDir + '\QuotaPilot.exe', '', InstalledDir, SW_SHOWNORMAL, ewNoWait, Code);
  Log('starting the tray again: ' + IntToStr(Ord(Result)));
end;

function InitializeSetup: Boolean;
begin
  Result := True;
  // Read now: setup writes this entry itself later. Empty when no earlier version is installed.
  if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Uninstall\{6F1D2C7A-3B9E-4C58-A5D1-7E4B2F90C3A8}_is1', 'Inno Setup: App Path', UpgradedDir) then
    UpgradedDir := RemoveBackslash(UpgradedDir)
  else
    UpgradedDir := '';
  TrayWasRunning := FileExists(InstalledDir + '\QuotaPilot.exe') and (RunTrayQuery('ForEach-Object { exit 0 }; exit 1') = 0);
  Log('tray was running: ' + IntToStr(Ord(TrayWasRunning)));
  // Nothing has been stopped yet: when the folder cannot be written, say no now, while the tray that started this setup can report it.
  if WizardSilent and RelaunchRequested and not InstallFolderWritable then
    Result := False;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if not (WizardSilent and RelaunchRequested) then
    Exit;
  if TrayWasRunning then
  begin
    Log('stopping the running tray: exit ' + IntToStr(RunTrayQuery('Stop-Process -Force -PassThru | Wait-Process -Timeout 15 -ErrorAction SilentlyContinue')));
    TrayStopped := True;
  end;
  if DirExists(InstalledDir) and not FilesReplaceable(InstalledDir) then
  begin
    FailureReason := 'files-in-use';
    Result := 'Some of the installed files are in use or cannot be replaced, so nothing was changed.';
  end;
end;

// Versions before 0.11.0 named the shortcuts QuotaPilot. Once the new files and shortcuts are in place, the old shortcut is removed, whether
// or not a desktop shortcut was chosen this time, but only when this is an upgrade in the same folder and the shortcut starts the program
// in it: on a first install, or when a QuotaPilot shortcut points anywhere else (a portable copy, something of the user's own) or cannot be
// read, it is left alone.
procedure RemoveOldShortcut(const Path: String);
var
  Shell, Link: Variant;
  Target: String;
begin
  if not FileExists(Path) then
    Exit;
  Target := '';
  try
    Shell := CreateOleObject('WScript.Shell');
    Link := Shell.CreateShortcut(Path);
    Target := Link.TargetPath;
  except
    Log('could not read ' + Path + ': ' + GetExceptionMessage);
  end;
  if CompareText(Target, ExpandConstant('{app}\QuotaPilot.exe')) <> 0 then
    Log('left alone, it does not start this copy: ' + Path)
  else if DeleteFile(Path) then
    Log('removed the shortcut with the old name: ' + Path)
  else
    Log('could not remove ' + Path);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
  begin
    InstallDone := True;
    if (UpgradedDir <> '') and (CompareText(UpgradedDir, RemoveBackslash(ExpandConstant('{app}'))) = 0) then
    begin
      RemoveOldShortcut(ExpandConstant('{autoprograms}\QuotaPilot.lnk'));
      RemoveOldShortcut(ExpandConstant('{autodesktop}\QuotaPilot.lnk'));
    end;
  end;
end;

procedure DeinitializeSetup;
begin
  if InstallDone then
    DeleteFile(ResultFile)
  else if TrayStopped then
  begin
    // The tray was stopped for this update and no update happened: start what is installed (the untouched or rolled-back files) and leave
    // the reason for it to show.
    if FailureReason = '' then
      FailureReason := 'not-installed';
    WriteResult('failed:' + FailureReason);
    StartTray;
  end;
end;

// Uninstall: first the command-line tool removes everything Coderation created outside this folder (settings, history,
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
      Result := MsgBox('Coderation could not remove everything it set up (exit code ' + IntToStr(ResultCode) + ').' + #13#10 + #13#10 +
        'Choose No to stop here: nothing else is removed, and you can run' + #13#10 + Cli + ' uninstall' + #13#10 +
        'to see what is left and finish. Choose Yes to remove the program files anyway.',
        mbError, MB_YESNO or MB_DEFBUTTON2) = IDYES;
  end;
end;
