; 阿舍雲端硬碟 App 的 Windows 安裝檔（Inno Setup 6）。由 build_installer.bat 編譯：它先跑 flutter build windows，
; 這裡把 build\windows\x64\runner\Release 整個資料夾裝進去。
;
; 裝在 %LocalAppData%\Programs\ArthurDriveApp、PrivilegesRequired=lowest：不需要系統管理員。
; 登入憑證與傳輸清單在 %AppData%\arthur-drive\Arthur Drive（Flutter 照 Runner.rc 的 CompanyName／ProductName 決定），
; 更新版本不會動到；解除安裝時才問要不要刪（預設「否」）。
; 安裝檔的檔名帶版本號（ArthurDrive-App-Setup-<版本>.exe，版本跟下面的 MyAppVersion 同一個來源）：
; 網頁的下載頁與 version.json 連到 GitHub Release 的 download/v<版本>/<檔名>。

#define MyAppName "阿舍雲端硬碟"
#define MyAppExeName "ArthurDriveApp.exe"
; 跟 windows\runner\main.cpp 的 kSingleInstanceMutex 一致。
#define RunningMutex "Local\io.github.arthurdrive.arthurDriveApp.SingleInstance"
#define BuiltExe AddBackslash(SourcePath) + "..\..\build\windows\x64\runner\Release\" + MyAppExeName
#if !FileExists(BuiltExe)
  #error 找不到 build\windows\x64\runner\Release\ArthurDriveApp.exe：請執行 build_installer.bat
#endif
; 版本號讀建好的執行檔（來源是 pubspec.yaml 的 version，例如 0.1.0+1 → 0.1.0.1），去掉最後的建置編號。
#define FullVersion GetVersionNumbersString(BuiltExe)
#define MyAppVersion Copy(FullVersion, 1, RPos(".", FullVersion) - 1)

[Setup]
AppId={{6D3C2B7E-4F1A-4C5D-9E8B-2A7F0C1D3E54}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppVerName={#MyAppName} {#MyAppVersion}
VersionInfoVersion={#MyAppVersion}
UninstallDisplayName={#MyAppName}
UninstallDisplayIcon={app}\{#MyAppExeName}
DefaultDirName={localappdata}\Programs\ArthurDriveApp
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=dist
OutputBaseFilename=ArthurDrive-App-Setup-{#MyAppVersion}
SetupIconFile=..\..\windows\runner\resources\app_icon.ico
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
; 更新時 App 可能還開著（或縮在系統匣傳檔）：請 Windows 先關掉它。
CloseApplications=yes
RestartApplications=no

[Tasks]
Name: "desktopicon"; Description: "在桌面建立捷徑"; GroupDescription: "捷徑："; Flags: unchecked

[Files]
; 先放執行檔，放好了才由 RemoveOldData 刪掉舊的 data，再放其他檔案：執行檔被防毒封住或還在使用中時，
; 安裝會停在第一個檔案，舊版原封不動。不要改回 [InstallDelete]：那會先刪掉舊檔，執行檔放不進去時新的舊的都不能用。
; 也不要在 PrepareToInstall 檢查寫不寫得進去：那時候 Windows 還沒關掉開著的 App，會誤擋更新。
Source: "..\..\build\windows\x64\runner\Release\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion; AfterInstall: RemoveOldData
Source: "..\..\build\windows\x64\runner\Release\*"; Excludes: "\{#MyAppExeName}"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "現在打開{#MyAppName}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: dirifempty; Name: "{app}"

[Code]
var
  WasRunning, Started, ExePlaced, Installed: Boolean;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  WasRunning := CheckForMutexes('{#RunningMutex}');
end;

{ Flutter 的 data 資料夾整個換掉，免得留下新版已經不用的檔案。 }
procedure RemoveOldData;
begin
  ExePlaced := True;
  DelTree(ExpandConstant('{app}\data'), True, True, True);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssInstall then
    Started := True;
  if CurStep = ssPostInstall then
    Installed := True;
end;

{ 執行檔放不進去、安裝停下來時：說明原因，剛才被關掉的 App 也叫回來（檔案沒動，照樣能用）。 }
procedure DeinitializeSetup;
var
  Exe: String;
  ResultCode: Integer;
begin
  if Installed or ExePlaced or not Started then
    Exit;
  Exe := ExpandConstant('{app}\{#MyAppExeName}');
  if WasRunning and FileExists(Exe) and not CheckForMutexes('{#RunningMutex}') then
    Exec(Exe, '', '', SW_SHOWNORMAL, ewNoWait, ResultCode);
  SuppressibleMsgBox('沒有裝好，原本的檔案都沒有換掉。' + #13#10#13#10 +
    '如果是這個檔案換不掉，可能是還在使用中，或被防毒軟體封住了：' + #13#10 + Exe + #13#10#13#10 +
    '請先關掉{#MyAppName}再重新執行安裝檔；還是不行的話，看看防毒軟體的隔離區，或重新開機再試。', mbError, MB_OK, IDOK);
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Data: String;
begin
  if CurUninstallStep <> usPostUninstall then
    Exit;
  Data := ExpandConstant('{userappdata}\arthur-drive\Arthur Drive');
  if not DirExists(Data) then
    Exit;
  if UninstallSilent then
    Exit;
  if MsgBox('要一併刪除這台電腦上的阿舍雲端硬碟資料嗎？' + #13#10#13#10 +
            '包括登入狀態與傳輸清單：' + #13#10 + Data + #13#10#13#10 +
            '下載好的檔案不會被刪除。只是要重新安裝的話請選「否」。',
            mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
    DelTree(Data, True, True, True);
end;
