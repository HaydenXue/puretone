; MELUNE v2.9.0-beta.3 NSIS Installer Hooks
; 1. Keeps underlying ProductName (`MELUNE`) immutable for seamless overwrite upgrades & zero data loss.
; 2. Creates localized Chinese Desktop & Start Menu shortcuts (`弥音.lnk`) with the rounded squircle icon
;    and cleans up legacy uppercase `MELUNE.lnk` shortcuts so Windows never displays duplicate icons (Issue #103).
; 3. Flushes Shell32 IconCache immediately.

!define MUI_ICON "${TAURIDIR}\icons\icon.ico"
!define MUI_UNICON "${TAURIDIR}\icons\icon.ico"
!define MELUNE_CN_SHORTCUT "弥音"

!macro NSIS_HOOK_PREFINISHPAGE
  Function MeluneCreateDesktopShortcutWithSquircle
    Call CreateOrUpdateDesktopShortcut
    ${If} ${FileExists} "$DESKTOP\${PRODUCTNAME}.lnk"
      Delete "$DESKTOP\${PRODUCTNAME}.lnk"
    ${EndIf}
    CreateShortcut "$DESKTOP\${MELUNE_CN_SHORTCUT}.lnk" "$INSTDIR\${MAINBINARYNAME}.exe" "" "$INSTDIR\melune-squircle-v281.ico" 0
    !insertmacro SetLnkAppUserModelId "$DESKTOP\${MELUNE_CN_SHORTCUT}.lnk"
    System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, i 0, i 0)'
    nsExec::ExecToLog '"$SYSDIR\ie4uinit.exe" -show'
  FunctionEnd
  !undef MUI_FINISHPAGE_SHOWREADME_FUNCTION
  !define MUI_FINISHPAGE_SHOWREADME_FUNCTION MeluneCreateDesktopShortcutWithSquircle
!macroend

!macro NSIS_HOOK_POSTINSTALL
  WriteRegStr SHCTX "${UNINSTKEY}" "DisplayName" "${MELUNE_CN_SHORTCUT} (MELUNE)"
  WriteRegStr SHCTX "${UNINSTKEY}" "DisplayIcon" "$\"$INSTDIR\melune-squircle-v281.ico$\""
  WriteRegStr SHCTX "Software\Classes\melune\DefaultIcon" "" "$\"$INSTDIR\melune-squircle-v281.ico$\",0"

  ${If} ${FileExists} "$SMPROGRAMS\${PRODUCTNAME}.lnk"
    Delete "$SMPROGRAMS\${PRODUCTNAME}.lnk"
    CreateShortcut "$SMPROGRAMS\${MELUNE_CN_SHORTCUT}.lnk" "$INSTDIR\${MAINBINARYNAME}.exe" "" "$INSTDIR\melune-squircle-v281.ico" 0
    !insertmacro SetLnkAppUserModelId "$SMPROGRAMS\${MELUNE_CN_SHORTCUT}.lnk"
  ${EndIf}

  ${If} $AppStartMenuFolder != ""
    ${If} ${FileExists} "$SMPROGRAMS\$AppStartMenuFolder\${PRODUCTNAME}.lnk"
      Delete "$SMPROGRAMS\$AppStartMenuFolder\${PRODUCTNAME}.lnk"
      CreateShortcut "$SMPROGRAMS\$AppStartMenuFolder\${MELUNE_CN_SHORTCUT}.lnk" "$INSTDIR\${MAINBINARYNAME}.exe" "" "$INSTDIR\melune-squircle-v281.ico" 0
      !insertmacro SetLnkAppUserModelId "$SMPROGRAMS\$AppStartMenuFolder\${MELUNE_CN_SHORTCUT}.lnk"
    ${EndIf}
  ${EndIf}

  ${If} ${FileExists} "$DESKTOP\${PRODUCTNAME}.lnk"
    Delete "$DESKTOP\${PRODUCTNAME}.lnk"
    CreateShortcut "$DESKTOP\${MELUNE_CN_SHORTCUT}.lnk" "$INSTDIR\${MAINBINARYNAME}.exe" "" "$INSTDIR\melune-squircle-v281.ico" 0
    !insertmacro SetLnkAppUserModelId "$DESKTOP\${MELUNE_CN_SHORTCUT}.lnk"
  ${EndIf}

  System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, i 0, i 0)'
  nsExec::ExecToLog '"$SYSDIR\ie4uinit.exe" -show'
!macroend

!macro NSIS_HOOK_POSTUNINSTALL
  ${If} ${FileExists} "$DESKTOP\${MELUNE_CN_SHORTCUT}.lnk"
    Delete "$DESKTOP\${MELUNE_CN_SHORTCUT}.lnk"
  ${EndIf}
  ${If} ${FileExists} "$SMPROGRAMS\${MELUNE_CN_SHORTCUT}.lnk"
    Delete "$SMPROGRAMS\${MELUNE_CN_SHORTCUT}.lnk"
  ${EndIf}
  ${If} $AppStartMenuFolder != ""
    ${If} ${FileExists} "$SMPROGRAMS\$AppStartMenuFolder\${MELUNE_CN_SHORTCUT}.lnk"
      Delete "$SMPROGRAMS\$AppStartMenuFolder\${MELUNE_CN_SHORTCUT}.lnk"
    ${EndIf}
  ${EndIf}
!macroend
