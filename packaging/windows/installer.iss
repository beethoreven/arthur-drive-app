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

[InstallDelete]
; Flutter 的 data 資料夾整個換掉，免得留下新版已經不用的檔案。
Type: filesandordirs; Name: "{app}\data"

[Files]
Source: "..\..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{autoprograms}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "現在打開{#MyAppName}"; Flags: nowait postinstall skipifsilent

[UninstallDelete]
Type: dirifempty; Name: "{app}"

[Code]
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
