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
  HELPER_NAME = 'FlClashHelperService';
  HELPER_REG_KEY = 'SYSTEM\CurrentControlSet\Services\FlClashHelperService';
  FIC_SCM_CONNECT = $0001;
  FIC_SERVICE_QUERY_STATUS = $0004;
  FIC_SERVICE_STOP = $0020;
  FIC_SERVICE_DELETE = $00010000;
  FIC_SERVICE_CONTROL_STOP = 1;
  FIC_SERVICE_STOPPED = 1;
  FIC_SERVICE_STOP_PENDING = 3;
  FIC_ERROR_SERVICE_NOT_ACTIVE = 1062;
  FIC_ERROR_SERVICE_DOES_NOT_EXIST = 1060;
  FIC_ERROR_SERVICE_MARKED_FOR_DELETE = 1072;
  FIC_FILE_ATTRIBUTE_DIRECTORY = $10;
  FIC_FILE_ATTRIBUTE_REPARSE_POINT = $400;
  FIC_INVALID_FILE_ATTRIBUTES = $FFFFFFFF;

type
  FIC_TServiceStatus = record
    ServiceType, CurrentState, ControlsAccepted, Win32ExitCode,
      ServiceSpecificExitCode, CheckPoint, WaitHint: DWORD;
  end;

var
  HelperWhoAmILine: String;

function FIC_GetFileAttributes(Name: String): DWORD;
  external 'GetFileAttributesW@kernel32.dll stdcall';
function FIC_OpenSCManager(MachineName, DatabaseName, DesiredAccess: DWORD): THandle;
  external 'OpenSCManagerW@advapi32.dll stdcall';
function FIC_OpenService(Manager: THandle; ServiceName: String; DesiredAccess: DWORD): THandle;
  external 'OpenServiceW@advapi32.dll stdcall';
function FIC_QueryServiceStatus(Service: THandle; var Status: FIC_TServiceStatus): Integer;
  external 'QueryServiceStatus@advapi32.dll stdcall';
function FIC_ControlService(Service: THandle; Control: DWORD; var Status: FIC_TServiceStatus): Integer;
  external 'ControlService@advapi32.dll stdcall';
function FIC_DeleteService(Service: THandle): Integer;
  external 'DeleteService@advapi32.dll stdcall';
function FIC_CloseServiceHandle(Handle: THandle): Integer;
  external 'CloseServiceHandle@advapi32.dll stdcall';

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
function OpenPortableMutex(dwDesiredAccess: DWORD; bInheritHandle: BOOL; lpName: String): THandle;
  external 'OpenMutexW@kernel32.dll stdcall';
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

procedure CaptureHelperWhoAmI(const Line: String; const Error, FirstLine: Boolean);
begin
  if Error then
    HelperWhoAmILine := ''
  else if FirstLine then
    HelperWhoAmILine := Trim(Line);
end;

function IsInstallerAccount(Sid: String): Boolean;
var
  i, Code: Integer;
  Suffix: String;
begin
  Result := False;
  if (Length(Sid) > 184) or (Pos('S-1-', Sid) <> 1) then Exit;
  for i := 5 to Length(Sid) do
    if (Sid[i] <> '-') and ((Sid[i] < '0') or (Sid[i] > '9')) then Exit;
  HelperWhoAmILine := '';
  try
    if not ExecAndLogOutput(ExpandConstant('{sys}\whoami.exe'), '/user /fo csv /nh',
        '', SW_HIDE, ewWaitUntilTerminated, Code, @CaptureHelperWhoAmI) then Exit;
    if Code <> 0 then Exit;
    Suffix := ',"' + Sid + '"';
    i := Length(HelperWhoAmILine) - Length(Suffix) + 1;
    if i > 1 then Result := CompareText(Copy(HelperWhoAmILine, i, Length(Suffix)), Suffix) = 0;
  except
    Log('Could not verify the legacy helper account.');
  end;
end;

function HasPlainAttributes(Path: String; Directory: Boolean): Boolean;
var
  Attr: DWORD;
begin
  Attr := FIC_GetFileAttributes(Path);
  Result := (Attr <> FIC_INVALID_FILE_ATTRIBUTES) and
            ((Attr and FIC_FILE_ATTRIBUTE_REPARSE_POINT) = 0) and
            (((Attr and FIC_FILE_ATTRIBUTE_DIRECTORY) <> 0) = Directory);
end;

function IsVerifiedLegacyHelper(ImagePath, InstalledHelper: String): Boolean;
var
  Root, LegacyDir, LegacyHelper, Prefix, Sid: String;
begin
  Result := False;
  Root := ExpandConstant('{commonpf64}');
  LegacyDir := AddBackslash(Root) + HELPER_NAME;
  LegacyHelper := AddBackslash(LegacyDir) + HELPER_NAME + '.exe';
  Prefix := '"' + LegacyHelper + '" --owner-sid ';
  if CompareText(Copy(ImagePath, 1, Length(Prefix)), Prefix) <> 0 then Exit;
  Sid := Copy(ImagePath, Length(Prefix) + 1, Length(ImagePath));
  if not IsInstallerAccount(Sid) then Exit;
  if not HasPlainAttributes(Root, True) or
     not HasPlainAttributes(LegacyDir, True) or
     not HasPlainAttributes(LegacyHelper, False) or
     not HasPlainAttributes(InstalledHelper, False) then Exit;
  try
    Result := CompareText(GetSHA256OfFile(LegacyHelper),
                          GetSHA256OfFile(InstalledHelper)) = 0;
  except
    Log('Could not compare the installed and legacy helpers.');
  end;
end;

// Stop/delete only the already verified service registration through the SCM.
// Never run a command line obtained from the service registry or delete its EXE.
function RetireVerifiedLegacyHelper(ExpectedImagePath: String): Boolean;
var
  Manager, Service: THandle;
  Status: FIC_TServiceStatus;
  CurrentImage: String;
  i: Integer;
  ErrorCode: DWORD;
begin
  Result := False;
  Manager := FIC_OpenSCManager(0, 0, FIC_SCM_CONNECT);
  if Manager = 0 then Exit;
  try
    Service := FIC_OpenService(Manager, HELPER_NAME, FIC_SERVICE_QUERY_STATUS or FIC_SERVICE_STOP or FIC_SERVICE_DELETE);
    if Service = 0 then Exit;
    try
      if not RegQueryStringValue(HKLM, HELPER_REG_KEY, 'ImagePath', CurrentImage) then Exit;
      if CompareText(Trim(CurrentImage), ExpectedImagePath) <> 0 then Exit;
      if FIC_QueryServiceStatus(Service, Status) = 0 then Exit;
      if (Status.CurrentState <> FIC_SERVICE_STOPPED) and
         (Status.CurrentState <> FIC_SERVICE_STOP_PENDING) then
        if FIC_ControlService(Service, FIC_SERVICE_CONTROL_STOP, Status) = 0 then
          if DLLGetLastError <> FIC_ERROR_SERVICE_NOT_ACTIVE then Exit;
      for i := 1 to 120 do
      begin
        if FIC_QueryServiceStatus(Service, Status) = 0 then Exit;
        if Status.CurrentState = FIC_SERVICE_STOPPED then Break;
        Sleep(250);
      end;
      if Status.CurrentState <> FIC_SERVICE_STOPPED then Exit;
      if not RegQueryStringValue(HKLM, HELPER_REG_KEY, 'ImagePath', CurrentImage) then Exit;
      if CompareText(Trim(CurrentImage), ExpectedImagePath) <> 0 then Exit;
      if FIC_DeleteService(Service) = 0 then
        if DLLGetLastError <> FIC_ERROR_SERVICE_MARKED_FOR_DELETE then Exit;
    finally
      FIC_CloseServiceHandle(Service);
    end;
    for i := 1 to 120 do
    begin
      Service := FIC_OpenService(Manager, HELPER_NAME, FIC_SERVICE_QUERY_STATUS);
      if Service = 0 then
      begin
        ErrorCode := DLLGetLastError;
        if ErrorCode = FIC_ERROR_SERVICE_DOES_NOT_EXIST then
        begin
          Result := True;
          Exit;
        end;
        if ErrorCode <> FIC_ERROR_SERVICE_MARKED_FOR_DELETE then Exit;
      end
      else
        FIC_CloseServiceHandle(Service);
      Sleep(250);
    end;
  finally
    FIC_CloseServiceHandle(Manager);
  end;
end;

function UnregisterHelperService(AllowLegacyUpgrade: Boolean): String;
var
  HelperPath: String;
  ImagePath: String;
  ResultCode: Integer;
begin
  Result := '';
  HelperPath := ExpandConstant('{app}\FlClashHelperService.exe');
  if not RegQueryStringValue(HKLM, HELPER_REG_KEY, 'ImagePath', ImagePath) then
    Exit;
  ImagePath := Trim(ImagePath);
  if not StartsWithExecutable(ImagePath, '"' + HelperPath + '"') and
     not ((Pos(' ', HelperPath) = 0) and (Pos(#9, HelperPath) = 0) and
          StartsWithExecutable(ImagePath, HelperPath)) then
  begin
    if not AllowLegacyUpgrade or not IsVerifiedLegacyHelper(ImagePath, HelperPath) then
      Result := CustomMessage('DifferentHelper')
    else if WaitForCoreFiles <> '' then
      Result := CustomMessage('CoreBusy')
    else if not RetireVerifiedLegacyHelper(ImagePath) then
      Result := CustomMessage('LegacyHelperBusy')
    else
      Log('Retired the verified legacy helper registration for an in-place upgrade.');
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

function PortablePathExistsOrUnknown(Path: String): Boolean;
var
  Attributes, Error: DWORD;
  Parent, Name: String;
  Entry: TFindRec;
begin
  Result := True;
  Attributes := FIC_GetFileAttributes(Path);
  if Attributes <> FIC_INVALID_FILE_ATTRIBUTES then Exit;
  Error := DLLGetLastError;
  if (Error <> 2) and (Error <> 3) then Exit;

  Parent := ExtractFileDir(Path);
  Name := ExtractFileName(Path);
  if (Parent = '') or (Parent = Path) or (Name = '') then Exit;
  Attributes := FIC_GetFileAttributes(Parent);
  if Attributes = FIC_INVALID_FILE_ATTRIBUTES then
  begin
    Error := DLLGetLastError;
    if (Error = 2) or (Error = 3) then
      Result := PortablePathExistsOrUnknown(Parent);
    Exit;
  end;
  if (Attributes and FIC_FILE_ATTRIBUTE_DIRECTORY) = 0 then Exit;

  if not FindFirst(AddBackslash(Parent) + '*', Entry) then Exit;
  try
    repeat
      if CompareText(Entry.Name, Name) = 0 then Exit;
    until not FindNext(Entry);
    Attributes := FIC_GetFileAttributes(Path);
    Result := Attributes <> FIC_INVALID_FILE_ATTRIBUTES;
    if not Result then
    begin
      Error := DLLGetLastError;
      Result := (Error <> 2) and (Error <> 3);
    end;
  finally
    FindClose(Entry);
  end;
end;

function PortableArtifactExistsOrUnknown(Name: String): Boolean;
begin
  Result := PortablePathExistsOrUnknown(AddBackslash(ExpandConstant('{app}')) + Name);
end;

function PortableDestinationError: String;
var
  Handle: THandle;
begin
  Result := '';
  if PortableArtifactExistsOrUnknown('FlClash.portable') or
     PortableArtifactExistsOrUnknown('portable-data') then
  begin
    Result := CustomMessage('PortableDestination');
    Exit;
  end;
  Handle := OpenPortableMutex(SYNCHRONIZE, False, 'Local\flclash.portable.active.v1');
  if Handle <> 0 then
  begin
    CloseHandle(Handle);
    Result := CustomMessage('PortableRunning');
  end
  else if DLLGetLastError <> 2 then
    Result := CustomMessage('PortableRunning');
end;

procedure ClearStaleProxy;
var
  AppPath: String;
  ResultCode: Integer;
begin
  if PortableDestinationError <> '' then Exit;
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
  Result := PortableDestinationError;
  if Result <> '' then Exit;
  Result := WaitForUpdatingApp;
  if Result <> '' then Exit;
  if not WaitForInteractiveExit(WizardSilent or IsAppUpdate) then
  begin
    Result := CustomMessage('ExitFromTray');
    Exit;
  end;
  Result := UnregisterHelperService(True);
  if Result = '' then Result := WaitForCoreFiles;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Error: String;
begin
  if CurStep = ssInstall then
  begin
    Error := PortableDestinationError;
    if Error <> '' then RaiseException(Error);
  end;
  if CurStep = ssPostInstall then
  begin
    ClearStaleProxy;
  end;
end;

function InitializeUninstall(): Boolean;
var
  Error: String;
begin
  Error := PortableDestinationError;
  if Error <> '' then
  begin
    Result := False;
    if not UninstallSilent then MsgBox(Error, mbError, MB_OK);
    Exit;
  end;
  Result := WaitForInteractiveExit(UninstallSilent);
  if not Result then Exit;
  Error := UnregisterHelperService(False);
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
    if PortableDestinationError <> '' then Exit;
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
chineseSimplified.PortableDestination=此目录包含便携版标记或数据，不能安装或卸载。请选择独立目录，保留现有数据。
english.PortableDestination=This folder contains portable application state or cannot be verified. Use a separate folder and retain existing data.
chineseSimplified.PortableRunning=便携版仍在运行，或无法确认其状态。请完全退出便携版后重试。
english.PortableRunning=Portable FlClash is running or its state cannot be verified. Exit it before continuing.
chineseSimplified.AskToQuit=FlClash 正在运行。是否让它保存设置、退出并继续？%n%n代理连接会暂时中断。选择“取消”将保留当前连接。
english.AskToQuit=Let FlClash save its settings and quit before continuing?%n%nThis briefly interrupts proxy connections. Cancel to keep the current session.
chineseSimplified.ExitFromTray=FlClash 仍在运行。请在任务栏右下角展开隐藏图标，右键单击 FlClash，选择“退出”，然后单击“重试”。%n%n关闭窗口只会隐藏应用。若已退出，请等待几秒后重试。
english.ExitFromTray=FlClash is still in use. In the taskbar notification area, show hidden icons, right-click FlClash and choose Exit, then click Retry.%n%nClosing the window may only hide it. If already closed, wait a few seconds and retry.
chineseSimplified.CoreBusy=内核或辅助服务仍在退出，尚未替换文件。请稍后再试。
english.CoreBusy=FlClash or its Core/Helper still has files open. No files were replaced.
chineseSimplified.DifferentHelper=无法确认当前辅助服务属于这份安装，未更改该服务。
english.DifferentHelper=The helper service belongs to another installation. It was not changed.
chineseSimplified.LegacyHelperBusy=无法确认旧版辅助服务已停止并注销，尚未覆盖程序文件。
english.LegacyHelperBusy=The legacy helper did not confirm shutdown and unregistration. Application files were not replaced.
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
