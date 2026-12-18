[Setup]
AppId=pl.nitka.filament
AppName=Filament
AppVersion=1.4.1
DefaultDirName={localappdata}\Programs\Filament
PrivilegesRequired=lowest
MinVersion=10.0
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\filament.exe
OutputBaseFilename=Filament-Setup-x64
OutputDir=..\build
SetupIconFile=..\windows\runner\resources\app_icon.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
[Languages]
Name: "pl"; MessagesFile: "compiler:Languages\Polish.isl"
[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
[Tasks]
Name: "autostart"; Description: "Autostart po zalogowaniu do Windows"; Flags: unchecked
[Icons]
Name: "{userstartup}\Filament"; Filename: "{app}\filament.exe"; WorkingDir: "{app}"; Tasks: autostart
Name: "{userprograms}\Filament"; Filename: "{app}\filament.exe"
Name: "{userdesktop}\Filament"; Filename: "{app}\filament.exe"
[Run]
Filename: "{app}\filament.exe"; Description: "Uruchom Filament"; Flags: nowait postinstall skipifsilent
