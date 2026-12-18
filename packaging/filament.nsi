Unicode true
Target amd64-unicode
!include "MUI2.nsh"
!include "WinVer.nsh"
Name "Filament"
OutFile "..\build\Filament-Setup-x64.exe"
RequestExecutionLevel user
InstallDir "$LOCALAPPDATA\Programs\Filament"
SetCompressor /SOLID lzma
!define PRODUCT_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\Filament"
!define MUI_ICON "..\windows\runner\resources\app_icon.ico"
!define MUI_UNICON "..\windows\runner\resources\app_icon.ico"
!define MUI_FINISHPAGE_RUN "$INSTDIR\filament.exe"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "Polish"

Function .onInit
  ${IfNot} ${AtLeastWin10}
    MessageBox MB_OK "Wymagany system Windows 10 lub nowszy."
    Abort
  ${EndIf}
FunctionEnd

Section "Filament"
  SectionIn RO
  SetShellVarContext current
  SetOutPath "$INSTDIR"
  File /r "..\build\desktop\*"
  WriteUninstaller "$INSTDIR\uninstall.exe"
  CreateShortcut "$SMPROGRAMS\Filament.lnk" "$INSTDIR\filament.exe"
  CreateShortcut "$DESKTOP\Filament.lnk" "$INSTDIR\filament.exe"
  WriteRegStr HKCU "${PRODUCT_KEY}" "DisplayName" "Filament"
  WriteRegStr HKCU "${PRODUCT_KEY}" "DisplayVersion" "1.4.1"
  WriteRegStr HKCU "${PRODUCT_KEY}" "DisplayIcon" "$INSTDIR\filament.exe"
  WriteRegStr HKCU "${PRODUCT_KEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
SectionEnd

Section /o "Autostart po zalogowaniu do Windows"
  SetShellVarContext current
  SetOutPath "$INSTDIR"
  CreateShortcut "$SMSTARTUP\Filament.lnk" "$INSTDIR\filament.exe"
SectionEnd

Section "Uninstall"
  SetShellVarContext current
  Delete "$SMSTARTUP\Filament.lnk"
  Delete "$SMPROGRAMS\Filament.lnk"
  Delete "$DESKTOP\Filament.lnk"
  DeleteRegKey HKCU "${PRODUCT_KEY}"
  Delete "$INSTDIR\filament.exe"
  Delete "$INSTDIR\flutter_windows.dll"
  Delete "$INSTDIR\sqlite3.dll"
  Delete "$INSTDIR\data\icudtl.dat"
  Delete "$INSTDIR\data\app.so"
  RMDir /r "$INSTDIR\data\flutter_assets"
  RMDir "$INSTDIR\data"
  Delete "$INSTDIR\uninstall.exe"
  RMDir "$INSTDIR"
SectionEnd
