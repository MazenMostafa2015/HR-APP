Unicode true
RequestExecutionLevel admin
SetCompressor /SOLID lzma
SetCompressorDictSize 64

!include "MUI2.nsh"
!include "LogicLib.nsh"
!include "WinVer.nsh"
!include "x64.nsh"

!ifndef PAYLOAD
  !error "PAYLOAD must point to the staged standalone server files"
!endif
!ifndef OUTPUT
  !define OUTPUT "release/SLL-Consult-ELMS-Server-Setup.exe"
!endif

!define PRODUCT_NAME "SLL-Consult ELMS Server"
!define PRODUCT_VERSION "1.0.0"
!define PRODUCT_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\SLLConsultELMSServer"
!define APP_KEY "Software\SLL-Consult\ELMS Server"
!define DATA_DIR "$WINDIR\..\ProgramData\SLL-Consult\ELMS"

Name "${PRODUCT_NAME} ${PRODUCT_VERSION}"
Caption "${PRODUCT_NAME} Setup"
OutFile "${OUTPUT}"
InstallDir "$PROGRAMFILES64\SLL-Consult\ELMS Server"
InstallDirRegKey HKLM "${APP_KEY}" "InstallDir"
ShowInstDetails show
ShowUninstDetails show

VIProductVersion "1.0.0.0"
VIAddVersionKey "ProductName" "${PRODUCT_NAME}"
VIAddVersionKey "CompanyName" "Mostafa Zeada"
VIAddVersionKey "FileDescription" "SLL-Consult ELMS Node.js Server and MariaDB Installer"
VIAddVersionKey "FileVersion" "${PRODUCT_VERSION}"
VIAddVersionKey "ProductVersion" "${PRODUCT_VERSION}"
VIAddVersionKey "LegalCopyright" "Copyright Mostafa Zeada"
VIAddVersionKey "OriginalFilename" "SLL-Consult-ELMS-Server-Setup.exe"

!define MUI_ABORTWARNING
!define MUI_FINISHPAGE_RUN "$SYSDIR\notepad.exe"
!define MUI_FINISHPAGE_RUN_PARAMETERS "${DATA_DIR}\.env"
!define MUI_FINISHPAGE_RUN_TEXT "Open the first-run server configuration (.env)"
!insertmacro MUI_PAGE_LICENSE "${PAYLOAD}/THIRD_PARTY_NOTICES.txt"
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_LANGUAGE "English"

Function .onInit
  SetRegView 64
  SetShellVarContext all
  ${IfNot} ${RunningX64}
    MessageBox MB_ICONSTOP|MB_OK "This installer contains the 64-bit server and database. Install it on 64-bit Windows 10 or later."
    Abort
  ${EndIf}
  ${IfNot} ${AtLeastWin10}
    MessageBox MB_ICONSTOP|MB_OK "SLL-Consult ELMS Server requires Windows 10 or later."
    Abort
  ${EndIf}
  IfFileExists "$INSTDIR\scripts\stop-services.ps1" 0 no_existing_services
  ExecWait '"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\scripts\stop-services.ps1" -AppRoot "$INSTDIR"' $0
  ${If} $0 != 0
    MessageBox MB_ICONSTOP|MB_OK "Could not stop the existing ELMS services. The setup was cancelled to avoid replacing files while services are running."
    Abort
  ${EndIf}
no_existing_services:
FunctionEnd

Section "Install SLL-Consult ELMS Server" SEC_INSTALL
  SetRegView 64
  SetShellVarContext all
  SetOutPath "$INSTDIR"
  File /r "${PAYLOAD}/*"
  CreateDirectory "$SMPROGRAMS\SLL-Consult ELMS Server"
  CreateShortcut "$SMPROGRAMS\SLL-Consult ELMS Server\Open Configuration.lnk" "$SYSDIR\notepad.exe" "${DATA_DIR}\.env"
  CreateShortcut "$SMPROGRAMS\SLL-Consult ELMS Server\Open Data Folder.lnk" "$SYSDIR\explorer.exe" "${DATA_DIR}"
  CreateShortcut "$SMPROGRAMS\SLL-Consult ELMS Server\Open Logs.lnk" "$SYSDIR\explorer.exe" "${DATA_DIR}\logs"
  WriteRegStr HKLM "${APP_KEY}" "InstallDir" "$INSTDIR"
  WriteRegStr HKLM "${PRODUCT_KEY}" "DisplayName" "${PRODUCT_NAME}"
  WriteRegStr HKLM "${PRODUCT_KEY}" "DisplayVersion" "${PRODUCT_VERSION}"
  WriteRegStr HKLM "${PRODUCT_KEY}" "Publisher" "Mostafa Zeada"
  WriteRegStr HKLM "${PRODUCT_KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKLM "${PRODUCT_KEY}" "UninstallString" "$\"$INSTDIR\uninstall.exe$\""
  WriteRegDWORD HKLM "${PRODUCT_KEY}" "NoModify" 1
  WriteRegDWORD HKLM "${PRODUCT_KEY}" "NoRepair" 1

  WriteUninstaller "$INSTDIR\uninstall.exe"
  DetailPrint "Provisioning the local MariaDB database and ELMS Windows services..."
  ExecWait '"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\scripts\install-server.ps1" -AppRoot "$INSTDIR" -DataRoot "${DATA_DIR}"' $0
  ${If} $0 != 0
    MessageBox MB_ICONSTOP|MB_OK "ELMS server installation failed with exit code $0. Review ${DATA_DIR}\logs and run SLL-Consult-ELMS-Server-Setup.exe again after fixing the issue. User data will be preserved."
    Abort
  ${EndIf}
SectionEnd

Section "Uninstall"
  SetRegView 64
  SetShellVarContext all
  DetailPrint "Stopping ELMS services; preserving database and attachment data..."
  ExecWait '"$SYSDIR\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "$INSTDIR\scripts\uninstall-server.ps1" -AppRoot "$INSTDIR" -DataRoot "${DATA_DIR}"' $0
  ${If} $0 != 0
    MessageBox MB_ICONEXCLAMATION|MB_OK "Service removal failed with exit code $0. No application files or registry entries were removed. Check Windows Services and retry the uninstall. User data remains in ${DATA_DIR}."
    Abort
  ${EndIf}
  Delete "$SMPROGRAMS\SLL-Consult ELMS Server\Open Configuration.lnk"
  Delete "$SMPROGRAMS\SLL-Consult ELMS Server\Open Data Folder.lnk"
  Delete "$SMPROGRAMS\SLL-Consult ELMS Server\Open Logs.lnk"
  RMDir "$SMPROGRAMS\SLL-Consult ELMS Server"
  DeleteRegKey HKLM "${PRODUCT_KEY}"
  DeleteRegKey HKLM "${APP_KEY}"
  RMDir /r "$INSTDIR"
  MessageBox MB_OK|MB_ICONINFORMATION "ELMS was removed. Its database, .env configuration, logs, and local attachments remain at ${DATA_DIR}. Delete that folder manually only after making any required backup."
SectionEnd
