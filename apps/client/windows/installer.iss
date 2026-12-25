; The installer: for one person, without the rights of an administrator, and with a single press.
; tool/build_windows.ps1 makes it with Inno Setup (https://jrsoftware.org/isinfo.php).
; Names what is installed the same way as CMakeLists.txt does.
#define Id "io.github.zackpollard.everyfin"
#define Name "Everyfin"
#if Suffix != ""
  #define Id Id + "." + Suffix
  #define Name Name + " (" + Suffix + ")"
#endif

[Setup]
AppId={#Id}
AppName={#Name}
AppVersion={#Version}
AppVerName={#Name}
AppPublisher={#Name}
AppPublisherURL=https://github.com/zackpollard/everyfin
VersionInfoVersion={#Version}
PrivilegesRequired=lowest
MinVersion=10.0.17763
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
DefaultDirName={autopf}\{#Name}
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
WizardStyle=modern dynamic
SetupIconFile=runner\everyfin.ico
UninstallDisplayIcon={app}\everyfin.exe
Compression=lzma2/max
SolidCompression=yes
; A copy that runs is told to go, and tells the server where someone stopped first.
CloseApplications=force
RestartApplications=no

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
RemoveSettings=Do you also want to delete your settings, and sign everyone out of Everyfin on this computer?%n%nIf you keep them, everything is as it was when you install it again.

[InstallDelete]
; Files that this version no longer has.
Type: filesandordirs; Name: "{app}\data"
Type: filesandordirs; Name: "{app}\licences"
Type: files; Name: "{app}\*.dll"

[Files]
Source: "{#Bundle}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#Name}"; Filename: "{app}\everyfin.exe"; AppUserModelID: "{#Id}"

[Run]
Filename: "{app}\everyfin.exe"; Description: "{cm:LaunchProgram,{#Name}}"; Flags: nowait postinstall skipifsilent

[Code]
const
  WM_CLOSE = $0010;
  { Longer than the app itself takes before it gives up. }
  Patience = 8000;
  Step = 100;

{ Only the installer can have Windows do this, so when removing the app it is done here. }
procedure CloseApp;
var
  Waited: Integer;
begin
  PostMessage(FindWindowByClassName('{#Id}'), WM_CLOSE, 0, 0);
  Waited := 0;
  while CheckForMutexes('{#Id}') and (Waited < Patience) do
  begin
    Sleep(Step);
    Waited := Waited + Step;
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  { Only now has it been asked whether it really should go. }
  if CurUninstallStep = usUninstall then
    CloseApp;
  if (CurUninstallStep = usPostUninstall) and not UninstallSilent
    and (MsgBox(CustomMessage('RemoveSettings'), mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES) then
    DelTree(ExpandConstant('{localappdata}\{#Id}'), True, True, True);
end;
