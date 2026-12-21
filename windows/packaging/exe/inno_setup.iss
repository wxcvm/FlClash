[Setup]
AppId={{APP_ID}}
AppVersion={{APP_VERSION}}
AppName={{DISPLAY_NAME}}
AppPublisher={{PUBLISHER_NAME}}
AppPublisherURL={{PUBLISHER_URL}}
AppSupportURL={{PUBLISHER_URL}}
AppUpdatesURL={{PUBLISHER_URL}}
DefaultDirName={{INSTALL_DIR_NAME}}
DisableProgramGroupPage=yes
SetupMutex=FlClash.Setup.Exclusive
CloseApplications=no
RestartApplications=no
OutputDir=.
OutputBaseFilename={{OUTPUT_BASE_FILENAME}}
Compression=lzma
SolidCompression=yes
SetupIconFile={{SETUP_ICON_FILE}}
WizardStyle=modern
PrivilegesRequired=admin
ArchitecturesAllowed={{ARCH}}
ArchitecturesInstallIn64BitMode={{ARCH}}

[Code]
const
  SYNCHRONIZE = $00100000;
  PROCESS_QUERY_LIMITED_INFORMATION = $1000;
  WAIT_OBJECT_0 = 0;

function OpenProcess(dwDesiredAccess: DWORD; bInheritHandle: BOOL; dwProcessId: DWORD): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function WaitForSingleObject(hHandle: THandle; dwMilliseconds: DWORD): DWORD;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function CloseHandle(hObject: THandle): BOOL;
  external 'CloseHandle@kernel32.dll stdcall';
function QueryFullProcessImageName(hProcess: THandle; dwFlags: DWORD; lpExeName: String; var lpdwSize: DWORD): BOOL;
  external 'QueryFullProcessImageNameW@kernel32.dll stdcall';
function GetLastError(): DWORD;
  external 'GetLastError@kernel32.dll stdcall';
function CreateFile(lpFileName: String; dwDesiredAccess, dwShareMode: DWORD; lpSecurityAttributes: Integer; dwCreationDisposition, dwFlagsAndAttributes: DWORD; hTemplateFile: THandle): THandle;
  external 'CreateFileW@kernel32.dll stdcall';

function NextRunner(Parent, Previous: HWND; ClassName: String; Title: Integer): HWND;
  external 'FindWindowExW@user32.dll stdcall';
function RunnerPid(Window: HWND; var ProcessId: DWORD): DWORD;
  external 'GetWindowThreadProcessId@user32.dll stdcall';
function QuitMessage(Name: String): DWORD;
  external 'RegisterWindowMessageW@user32.dll stdcall';

// /updatefrom exits via the application's own update coordinator.
function UpdatingAppPid: Integer;
begin
  Result := StrToIntDef(ExpandConstant('{param:updatefrom|0}'), 0);
end;

function InstalledFileAvailable(FileName: String): Boolean;
var
  Path: String;
  Handle: THandle;
begin
  Path := AddBackslash(ExpandConstant('{app}')) + FileName;
  Result := True;
  if not FileExists(Path) then Exit;
  Handle := CreateFile(Path, $40000000, 7, 0, 3, 0, 0);
  Result := Handle <> THandle(-1);
  if Result then CloseHandle(Handle);
end;

function WaitForCoreFiles: String;
var
  Attempt: Integer;
begin
  for Attempt := 1 to 80 do
  begin
    if InstalledFileAvailable('concord\concord.exe') and
       InstalledFileAvailable('FlClashCore.exe') and
       InstalledFileAvailable('FlClashHelperService.exe') and
       InstalledFileAvailable('{{EXECUTABLE_NAME}}') then
    begin
      Result := '';
      Exit;
    end;
    Sleep(100);
  end;
  Result := CustomMessage('CoreBusy');
end;

function IsAppUpdate: Boolean;
begin
  Result := UpdatingAppPid > 0;
end;

function IsUnwatchedAppUpdate: Boolean;
begin
  Result := IsAppUpdate and (ExpandConstant('{param:watchupdate|}') = '');
end;

function WaitForUpdatingApp: String;
var
  Handle: THandle;
  Image: String;
  Size: DWORD;
begin
  Result := '';
  if not IsAppUpdate then
    Exit;
  Handle := OpenProcess(SYNCHRONIZE or PROCESS_QUERY_LIMITED_INFORMATION, False, UpdatingAppPid);
  if Handle = 0 then
  begin
    if GetLastError() <> 87 then
      Result := 'The updating application could not be identified. No files were replaced.';
    Exit;
  end;
  try
    Size := 32768;
    SetLength(Image, Size);
    if not QueryFullProcessImageName(Handle, 0, Image, Size) then
    begin
      Result := 'The updating process path could not be verified.';
      Exit;
    end;
    SetLength(Image, Size);
    if CompareText(Image, ExpandConstant('{app}\{{EXECUTABLE_NAME}}')) <> 0 then
    begin
      Result := 'The updating process belongs to another installation.';
      Exit;
    end;
    if WaitForSingleObject(Handle, 15000) <> WAIT_OBJECT_0 then
      Result := 'FlClash has not exited. The existing installation was retained.';
  finally
    CloseHandle(Handle);
  end;
end;

procedure AskRunningAppToQuit;
var
  Window: HWND;
  Handle: THandle;
  Image: String;
  Size, ProcessId, MessageId: DWORD;
begin
  MessageId := QuitMessage('flclash.window.setup.quit.v1');
  if MessageId = 0 then Exit;
  Window := 0;
  repeat
    Window := NextRunner(0, Window, 'FLUTTER_RUNNER_WIN32_WINDOW', 0);
    if Window = 0 then Exit;
    if RunnerPid(Window, ProcessId) <> 0 then
    begin
      Handle := OpenProcess(SYNCHRONIZE or PROCESS_QUERY_LIMITED_INFORMATION, False, ProcessId);
      if Handle <> 0 then
      try
        Size := 32768;
        SetLength(Image, Size);
        if QueryFullProcessImageName(Handle, 0, Image, Size) then
        begin
          SetLength(Image, Size);
          if CompareText(Image, ExpandConstant('{app}\{{EXECUTABLE_NAME}}')) = 0 then
          begin
            if (RunnerPid(Window, Size) <> 0) and (Size = ProcessId) then
            begin
              PostMessage(Window, MessageId, 0, 0);
              WaitForSingleObject(Handle, 2500);
            end;
            Exit;
          end;
        end;
      finally
        CloseHandle(Handle);
      end;
    end;
  until False;
end;

function WaitForInteractiveExit(Silent: Boolean): Boolean;
begin
  Result := InstalledFileAvailable('{{EXECUTABLE_NAME}}');
  if Result or Silent then Exit;
  if MsgBox(CustomMessage('AskToQuit'), mbConfirmation, MB_OKCANCEL) <> IDOK then Exit;
  AskRunningAppToQuit;
  while not InstalledFileAvailable('{{EXECUTABLE_NAME}}') do
    if MsgBox(CustomMessage('ExitFromTray'), mbInformation, MB_RETRYCANCEL) <> IDRETRY then Exit;
  Result := True;
end;

function StartsWithExecutable(ImagePath, Executable: String): Boolean;
begin
  Result := (CompareText(ImagePath, Executable) = 0) or
            (CompareText(Copy(ImagePath, 1, Length(Executable) + 1), Executable + ' ') = 0) or
            (CompareText(Copy(ImagePath, 1, Length(Executable) + 1), Executable + #9) = 0);
end;

function UnregisterHelperService: String;
var
  HelperPath: String;
  ImagePath: String;
  ResultCode: Integer;
begin
  Result := '';
  HelperPath := ExpandConstant('{app}\FlClashHelperService.exe');
  if not RegQueryStringValue(HKLM, 'SYSTEM\CurrentControlSet\Services\FlClashHelperService', 'ImagePath', ImagePath) then
    Exit;
  ImagePath := Trim(ImagePath);
  if not StartsWithExecutable(ImagePath, '"' + HelperPath + '"') and
     not ((Pos(' ', HelperPath) = 0) and (Pos(#9, HelperPath) = 0) and
          StartsWithExecutable(ImagePath, HelperPath)) then
  begin
    Result := 'The helper service belongs to another installation. It was not changed.';
    Exit;
  end;
  if FileExists(HelperPath) then
  begin
    if not Exec(HelperPath, 'uninstall', '', SW_HIDE, ewWaitUntilTerminated, ResultCode) then
      Result := 'The helper service could not be stopped.'
    else if ResultCode <> 0 then
      Result := 'The helper service did not confirm shutdown.';
  end
  else
  begin
    Result := 'The registered helper executable is missing.';
  end;
end;

procedure ClearStaleProxy;
var
  AppPath: String;
  ResultCode: Integer;
begin
  AppPath := ExpandConstant('{app}\\{{EXECUTABLE_NAME}}');
  if FileExists(AppPath) then
  begin
    Exec(AppPath, '--clear-stale-proxy', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  end;
end;

function PointsIntoApp(Value: String): Boolean;
begin
  Result := Pos(Lowercase(AddBackslash(ExpandConstant('{app}'))), Lowercase(Value)) > 0;
end;

// The value name is appName, which DISPLAY_NAME follows, and the schemes are
// protocolSchemes, both in lib/common.
procedure RemoveUserRegistrations;
var
  Schemes: TArrayOfString;
  Value: String;
  i: Integer;
begin
  if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{{DISPLAY_NAME}}', Value) and PointsIntoApp(Value) then
  begin
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{{DISPLAY_NAME}}');
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', '{{DISPLAY_NAME}}');
  end;

  Schemes := ['clash', 'clashmeta', 'flclash'];
  for i := 0 to GetArrayLength(Schemes)-1 do
  begin
    if RegQueryStringValue(HKCU, 'Software\Classes\' + Schemes[i] + '\shell\open\command', '', Value) and PointsIntoApp(Value) then
    begin
      RegDeleteKeyIncludingSubkeys(HKCU, 'Software\Classes\' + Schemes[i]);
    end;
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := WaitForUpdatingApp;
  if Result <> '' then Exit;
  if not WaitForInteractiveExit(WizardSilent or IsAppUpdate) then
  begin
    Result := CustomMessage('ExitFromTray');
    Exit;
  end;
  Result := UnregisterHelperService;
  if Result = '' then Result := WaitForCoreFiles;
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
  begin
    ClearStaleProxy;
  end;
end;

function InitializeUninstall(): Boolean;
var
  Error: String;
begin
  Result := WaitForInteractiveExit(UninstallSilent);
  if not Result then Exit;
  Error := UnregisterHelperService;
  if Error = '' then Error := WaitForCoreFiles;
  Result := Error = '';
  if not Result then
  begin
    MsgBox(Error, mbError, MB_OK);
    Exit;
  end;
  ClearStaleProxy;
end;

// path_provider names these folders after CompanyName and ProductName in
// windows/runner/Runner.rc.
procedure RemoveUserData;
begin
  DelTree(ExpandConstant('{userappdata}\com.follow\clash'), True, True, True);
  DelTree(ExpandConstant('{localappdata}\com.follow\clash'), True, True, True);
  RemoveDir(ExpandConstant('{userappdata}\com.follow'));
  RemoveDir(ExpandConstant('{localappdata}\com.follow'));
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then
  begin
    RemoveUserRegistrations;
    if not UninstallSilent and (MsgBox(CustomMessage('RemoveUserData'), mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES) then
    begin
      RemoveUserData;
    end;
  end;
end;

[Languages]
Name: "chineseSimplified"; MessagesFile: "{{CHINESE_SIMPLIFIED_MESSAGES}}"
Name: "english"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
chineseSimplified.AskToQuit=FlClash 正在运行。是否让它保存设置、退出并继续？%n%n代理连接会暂时中断。选择“取消”将保留当前连接。
english.AskToQuit=Let FlClash save its settings and quit before continuing?%n%nThis briefly interrupts proxy connections. Cancel to keep the current session.
chineseSimplified.ExitFromTray=FlClash 仍在运行。请在任务栏右下角展开隐藏图标，右键单击 FlClash，选择“退出”，然后单击“重试”。%n%n关闭窗口只会隐藏应用。若已退出，请等待几秒后重试。
english.ExitFromTray=FlClash is still in use. In the taskbar notification area, show hidden icons, right-click FlClash and choose Exit, then click Retry.%n%nClosing the window may only hide it. If already closed, wait a few seconds and retry.
chineseSimplified.CoreBusy=内核或辅助服务仍在退出，尚未替换文件。请稍后再试。
english.CoreBusy=FlClash or its Core/Helper still has files open. No files were replaced.
english.RemoveUserData=Also delete your profiles and settings?

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
[Files]
Source: "{{SOURCE_DIR}}\\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
; NOTE: Don't use "Flags: ignoreversion" on any shared system files

[Icons]
Name: "{autoprograms}\\{{DISPLAY_NAME}}"; Filename: "{app}\\{{EXECUTABLE_NAME}}"
Name: "{autodesktop}\\{{DISPLAY_NAME}}"; Filename: "{app}\\{{EXECUTABLE_NAME}}"; Tasks: desktopicon
[Run]
Filename: "{app}\\{{EXECUTABLE_NAME}}"; Description: "{cm:LaunchProgram,{{DISPLAY_NAME}}}"; Flags: runasoriginaluser nowait postinstall skipifsilent
Filename: "{app}\\{{EXECUTABLE_NAME}}"; Flags: runasoriginaluser nowait; Check: IsUnwatchedAppUpdate
