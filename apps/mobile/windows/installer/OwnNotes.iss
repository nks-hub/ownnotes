[Setup]
AppId={{360923C3-73EB-4CAD-A0B3-745FB22F741D}
AppName=OwnNotes
AppPublisher=NKS Hub
AppVersion={#AppVersion}
DefaultDirName={localappdata}\Programs\OwnNotes
DefaultGroupName=OwnNotes
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0
OutputDir={#OutputDir}
OutputBaseFilename={#Stem}-setup
SetupIconFile=..\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\OwnNotes.exe
VersionInfoVersion={#NumericVersion}
VersionInfoCompany=NKS Hub
VersionInfoDescription=OwnNotes installer
VersionInfoProductName=OwnNotes
VersionInfoProductVersion={#NumericVersion}
LicenseFile={#LicensePath}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
CloseApplicationsFilter=OwnNotes.exe,*.dll,app.so
RestartApplications=no

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "czech"; MessagesFile: "compiler:Languages\Czech.isl"

[CustomMessages]
english.NewerVersionInstalled=A newer version of OwnNotes is already installed.
czech.NewerVersionInstalled=V počítači je již novější verze OwnNotes.

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "{#BundleDir}\OwnNotes.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#BundleDir}\crashpad_handler.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#BundleDir}\*.dll"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#BundleDir}\data\app.so"; DestDir: "{app}\data"; Flags: ignoreversion
Source: "{#BundleDir}\data\icudtl.dat"; DestDir: "{app}\data"; Flags: ignoreversion
Source: "{#BundleDir}\data\flutter_assets\*"; DestDir: "{app}\data\flutter_assets"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#LicensePath}"; DestDir: "{app}"; DestName: "LICENSE.txt"; Flags: ignoreversion

[Icons]
Name: "{group}\OwnNotes"; Filename: "{app}\OwnNotes.exe"; WorkingDir: "{app}"; AppUserModelID: "com.nkshub.nextcloudnotes"
Name: "{userdesktop}\OwnNotes"; Filename: "{app}\OwnNotes.exe"; WorkingDir: "{app}"; AppUserModelID: "com.nkshub.nextcloudnotes"; Tasks: desktopicon

[Run]
Filename: "{app}\OwnNotes.exe"; Description: "{cm:LaunchProgram,OwnNotes}"; WorkingDir: "{app}"; Flags: nowait postinstall skipifsilent
Filename: "{app}\OwnNotes.exe"; WorkingDir: "{app}"; Flags: nowait skipifnotsilent; Check: IsAutoUpdate

[Code]
function IsAutoUpdate: Boolean;
begin
  Result := ExpandConstant('{param:AUTORESTART|0}') = '1';
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  InstalledMS, InstalledLS, SetupMS, SetupLS: Cardinal;
begin
  Result := '';
  if GetVersionNumbers(ExpandConstant('{app}\OwnNotes.exe'), InstalledMS, InstalledLS) and
     GetVersionNumbers(ExpandConstant('{srcexe}'), SetupMS, SetupLS) and
     ((InstalledMS > SetupMS) or ((InstalledMS = SetupMS) and (InstalledLS > SetupLS))) then
    Result := ExpandConstant('{cm:NewerVersionInstalled}');
end;
