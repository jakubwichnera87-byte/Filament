Unicode true
Target amd64-unicode
!include "MUI2.nsh"
!include "WinVer.nsh"
!include "FileFunc.nsh"
Var UpdateMode
Name "Filament"
OutFile "..\build\Filament-Setup-x64.exe"
RequestExecutionLevel user
InstallDir "$LOCALAPPDATA\Programs\Filament"
SetCompressor /SOLID lzma
!define PRODUCT_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\Filament"
!define MUI_ICON "..\windows\runner\resources\app_icon.ico"
!define MUI_UNICON "..\windows\runner\resources\app_icon.ico"
!define MUI_FINISHPAGE_RUN "$INSTDIR\filament.exe"
!define MUI_PAGE_CUSTOMFUNCTION_PRE SkipOnUpdate
!insertmacro MUI_PAGE_WELCOME
!define MUI_PAGE_CUSTOMFUNCTION_PRE SkipOnUpdate
!insertmacro MUI_PAGE_COMPONENTS
!insertmacro MUI_PAGE_INSTFILES
!define MUI_PAGE_CUSTOMFUNCTION_PRE SkipOnUpdate
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "Polish"

Function SkipOnUpdate
  ${If} $UpdateMode == "1"
    Abort
  ${EndIf}
FunctionEnd

Function .onInit
  ${IfNot} ${AtLeastWin10}
    MessageBox MB_OK "Wymagany system Windows 10 lub nowszy."
    Abort
  ${EndIf}
  ${GetParameters} $0
  ClearErrors
  ${GetOptions} $0 "/FILAMENTUPDATE" $1
  ${IfNot} ${Errors}
    StrCpy $UpdateMode "1"
    SetAutoClose true
    ; The Flutter host exits only after starting this installer. Do not
    ; replace its libraries while the previous process still holds them.
    StrCpy $1 150
    waitHost:
      System::Call 'kernel32::OpenMutexW(i 0x00100000, i 0, w "Local\pl.nitka.Filament") p.r0'
      ${If} $0 != 0
        System::Call 'kernel32::CloseHandle(p r0)'
        Sleep 100
        IntOp $1 $1 - 1
        IntCmp $1 0 stillOpen waitHost waitHost
      ${EndIf}
      Goto ready
    stillOpen:
      MessageBox MB_OK "Zamknij Filament i ponów aktualizację."
      Abort
    ready:
  ${EndIf}
  ClearErrors
FunctionEnd

Function .onInstSuccess
  ${If} $UpdateMode == "1"
    SetOutPath "$INSTDIR"
    Exec '"$INSTDIR\filament.exe"'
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
  WriteRegStr HKCU "${PRODUCT_KEY}" "DisplayVersion" "1.5.0"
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
