@echo off
rem ===========================================================================
rem  Instalador Fastboot de TWRP 3.7.0_9-0 (Kernel 6.6 LTS)
rem  Para Canaima / ECS TR10RS1 (TR10RS1_1 / Intel Bay Trail baylake)
rem
rem  Flashea por defecto:
rem    1) ESP      <- esp.img (si existe junto al script y no se usa --recovery-only)
rem    2) recovery <- twrp_recovery.img
rem
rem  Luego ejecuta 'fastboot oem reboot recovery' para entrar directo a TWRP.
rem  Nota: texto ASCII puro para evitar caracteres rotos en consolas CP850/CP1252.
rem ===========================================================================

setlocal EnableExtensions DisableDelayedExpansion
title Instalar TWRP 3.7.0_9-0 - Canaima / ECS TR10RS1

rem --- Detectar doble clic para mantener la ventana abierta al final ---------
set "PAUSE_AT_END="
echo %cmdcmdline% | find /i "%~nx0" >nul 2>&1 && set "PAUSE_AT_END=1"

rem --- Carpeta del script, sin barra final -----------------------------------
set "SCRIPT_DIR=%~dp0"
if "%SCRIPT_DIR:~-1%"=="\" set "SCRIPT_DIR=%SCRIPT_DIR:~0,-1%"

set "ESP_IMG=%SCRIPT_DIR%\esp.img"
set "TWRP_IMG=%SCRIPT_DIR%\twrp_recovery.img"

rem --- Prioridad de fastboot.exe ---------------------------------------------
rem 1) Variable FASTBOOT
rem 2) fastboot.exe junto al script
rem 3) ..\..\ANDROID-SDK-LINUX\platform-tools-windows\fastboot.exe
rem 4) fastboot en PATH
if not defined FASTBOOT goto :find_fastboot
goto :fastboot_set

:find_fastboot
if exist "%SCRIPT_DIR%\fastboot.exe" (
  set "FASTBOOT=%SCRIPT_DIR%\fastboot.exe"
  goto :fastboot_set
)
if exist "%SCRIPT_DIR%\..\..\ANDROID-SDK-LINUX\platform-tools-windows\fastboot.exe" (
  set "FASTBOOT=%SCRIPT_DIR%\..\..\ANDROID-SDK-LINUX\platform-tools-windows\fastboot.exe"
  goto :fastboot_set
)
set "FASTBOOT=fastboot"

:fastboot_set
set "CHECK_DEVICE=true"
set "FLASH_ESP=auto"
set "DRY_RUN=false"
set "ASSUME_YES=false"

if defined TEMP (
  set "TMPOUT=%TEMP%\tr10rs1_twrp_%RANDOM%.tmp"
) else (
  set "TMPOUT=%SCRIPT_DIR%\tr10rs1_twrp_%RANDOM%.tmp"
)

:parse_args
if "%~1"=="" goto :args_done
if /i "%~1"=="--force" goto :arg_force
if /i "%~1"=="--recovery-only" goto :arg_recovery_only
if /i "%~1"=="--dry-run" goto :arg_dry_run
if /i "%~1"=="-y" goto :arg_yes
if /i "%~1"=="--yes" goto :arg_yes
if /i "%~1"=="-h" goto :arg_help
if /i "%~1"=="--help" goto :arg_help
if /i "%~1"=="/?" goto :arg_help
echo Error: opcion desconocida '%~1'.>&2
echo Usa --help para ver las opciones disponibles.>&2
goto :fail

:arg_force
set "CHECK_DEVICE=false"
shift
goto :parse_args

:arg_recovery_only
set "FLASH_ESP=false"
shift
goto :parse_args

:arg_dry_run
set "DRY_RUN=true"
shift
goto :parse_args

:arg_yes
set "ASSUME_YES=true"
shift
goto :parse_args

:arg_help
echo Uso: %~nx0 [opciones]
echo.
echo Flashea TWRP 3.7.0_9-0 (twrp_recovery.img) y opcionalmente esp.img
echo en la tablet Canaima / ECS TR10RS1 (baylake / TR10RS1_1).
echo.
echo Opciones:
echo   --recovery-only  Flashea solo recovery (omite esp.img; util si ya usas ROM 8.1/11).
echo   --force          Omite la verificacion de dispositivo (getvar product/kernel).
echo   --dry-run        Valida los archivos y muestra los comandos sin ejecutarlos.
echo   -y, --yes        No pide confirmacion interactiva.
echo   -h, --help       Muestra esta ayuda.
echo.
echo Variable de entorno:
echo   FASTBOOT         Ruta al binario fastboot.exe.
goto :ok_end

:args_done
echo.
echo ****************************************************
echo *** Instalar TWRP 3.7.0_9-0 (Kernel 6.6 LTS)     ***
echo *** Canaima / ECS TR10RS1 (Droidboot / Fastboot) ***
echo ****************************************************
echo.

rem --- Verificar fastboot ----------------------------------------------------
if exist "%FASTBOOT%" goto :fb_ok
where "%FASTBOOT%" >nul 2>&1
if not errorlevel 1 goto :fb_ok
echo Error: no se encontro '%FASTBOOT%'.>&2
echo Copia fastboot.exe (y sus DLL) junto a este script o agregalo al PATH.>&2
goto :fail

:fb_ok
rem --- Verificar imagenes requeridas -----------------------------------------
call :require_file "%TWRP_IMG%"
if errorlevel 1 goto :fail

rem Verificar limite fisico de 24 MiB (25165824 bytes) de la particion /recovery
for %%F in ("%TWRP_IMG%") do set "TWRP_SIZE=%%~zF"
if %TWRP_SIZE% GTR 25165824 (
  echo Error: twrp_recovery.img (%TWRP_SIZE% bytes^) excede el limite de 24 MiB de /recovery.>&2
  goto :fail
)

if /i "%FLASH_ESP%"=="false" goto :esp_disabled
if exist "%ESP_IMG%" (
  call :require_file "%ESP_IMG%"
  if errorlevel 1 goto :fail
  set "FLASH_ESP=true"
  goto :esp_ready
)
set "FLASH_ESP=false"
goto :esp_ready

:esp_disabled
set "FLASH_ESP=false"

:esp_ready
echo Fastboot  : %FASTBOOT%
echo Recovery  : %TWRP_IMG% (%TWRP_SIZE% bytes)
if /i "%FLASH_ESP%"=="true" echo ESP       : %ESP_IMG%
if /i not "%FLASH_ESP%"=="true" echo ESP       : omitido (--recovery-only o esp.img ausente)
echo.
echo NOTA: Este paso NO borra tus datos (/data) ni modifica la tabla GPT.
echo.

rem --- Confirmacion interactiva (sin bloque con parentesis!) -----------------
if /i "%DRY_RUN%"=="true" goto :after_confirm
if /i "%ASSUME_YES%"=="true" goto :after_confirm
set "CONFIRM="
set /p "CONFIRM=Deseas continuar? Escribe SI para confirmar: "
for /f "tokens=1 delims= " %%C in ("%CONFIRM%") do set "CONFIRM=%%C"
if /i "%CONFIRM%"=="SI" goto :confirmed
if /i "%CONFIRM%"=="S" goto :confirmed
if /i "%CONFIRM%"=="Y" goto :confirmed
if /i "%CONFIRM%"=="YES" goto :confirmed
echo Operacion cancelada por el usuario.
goto :ok_end

:confirmed
echo.

:after_confirm
echo Asegurate de que la tablet este en modo Droidboot (Fastboot):
echo   1) Apaga la tablet completamente.
echo   2) Manten presionado [Power] + [Vol+] hasta entrar en Droidboot
echo      (o ejecuta 'adb reboot bootloader' desde Android).
echo   3) Conectala al PC por cable USB.
echo.

if /i "%DRY_RUN%"=="true" (
  echo [dry-run] Omitiendo deteccion USB y verificacion getvar.
  echo.
  goto :do_flash
)

echo Verificando dispositivo en modo fastboot...
call "%FASTBOOT%" devices >"%TMPOUT%" 2>&1
set "DEV_FOUND="
for /f "usebackq tokens=1,2" %%A in ("%TMPOUT%") do (
  if not "%%B"=="" if not defined DEV_FOUND set "DEV_FOUND=%%A"
)
if defined DEV_FOUND goto :device_present
echo Error: no se detecto ninguna tablet en modo fastboot.>&2
echo Verifica el cable USB y los drivers ADB/Fastboot de Intel.>&2
goto :fail

:device_present
echo Dispositivo detectado:
type "%TMPOUT%"
echo.

rem --- Verificacion de dispositivo (sin bloques parentesis!) -----------------
if /i not "%CHECK_DEVICE%"=="true" goto :do_flash
call :get_fb_var product DEV_PRODUCT
call :get_fb_var kernel DEV_KERNEL
set "SHOW_PRODUCT=%DEV_PRODUCT%"
set "SHOW_KERNEL=%DEV_KERNEL%"
if not defined SHOW_PRODUCT set "SHOW_PRODUCT=(vacio)"
if not defined SHOW_KERNEL set "SHOW_KERNEL=(vacio)"
echo getvar product : %SHOW_PRODUCT%
echo getvar kernel  : %SHOW_KERNEL%

if /i "%DEV_PRODUCT%"=="baylake" goto :product_ok
if /i "%DEV_PRODUCT%"=="TR10RS1_1" goto :product_ok
goto :bad_device

:product_ok
if not defined DEV_KERNEL goto :device_verified
if /i "%DEV_KERNEL%"=="droidboot" goto :device_verified
goto :bad_device

:device_verified
echo Dispositivo verificado correctamente (TR10RS1 / %DEV_PRODUCT%).
echo.

:do_flash
if /i "%FLASH_ESP%"=="true" goto :flash_with_esp
echo Flasheando TWRP en /recovery...
call :run_fb flash recovery "%TWRP_IMG%"
if errorlevel 1 goto :fail
goto :do_reboot

:flash_with_esp
echo Flasheando ESP y TWRP...
call :run_fb flash ESP "%ESP_IMG%"
if errorlevel 1 goto :fail
call :run_fb flash recovery "%TWRP_IMG%"
if errorlevel 1 goto :fail

:do_reboot
echo Reiniciando automaticamente en TWRP (oem reboot recovery)...
set "REBOOT_OK=true"
call :run_fb oem reboot recovery
if errorlevel 1 set "REBOOT_OK=false"

echo.
echo ****************************************************
echo *** LISTO! TWRP 3.7.0_9-0 instalado con exito.   ***
echo ****************************************************
echo.
if /i "%REBOOT_OK%"=="true" goto :reboot_msg_ok
echo AVISO: No se pudo reiniciar automaticamente en TWRP.
echo En Droidboot, usa [Vol+] / [Vol-] para elegir RECOVERY y pulsa [Power].
echo.
goto :ok_end

:reboot_msg_ok
echo La tablet se esta reiniciando automaticamente en TWRP.
echo (Si sigue en Droidboot, elige RECOVERY con [Vol+] / [Vol-] y pulsa [Power].)
echo.
goto :ok_end

:bad_device
echo.>&2
echo Error: dispositivo incompatible.>&2
echo Se esperaba product='baylake' o 'TR10RS1_1' y kernel='droidboot'.>&2
echo Si estas completamente seguro, usa --force para omitir esta comprobacion.>&2
goto :fail

:require_file
if not exist "%~1" (
  echo Error: falta el archivo requerido: %~1>&2
  exit /b 1
)
for %%F in ("%~1") do (
  if %%~zF LEQ 0 (
    echo Error: el archivo requerido esta vacio: %~1>&2
    exit /b 1
  )
)
exit /b 0

:get_fb_var
set "%~2="
call "%FASTBOOT%" getvar %~1 >"%TMPOUT%" 2>&1
for /f "usebackq tokens=1,* delims=:" %%A in ("%TMPOUT%") do (
  call :parse_fb_line "%%A" "%%B" "%~1" "%~2"
)
exit /b 0

:parse_fb_line
set "FB_KEY=%~1"
set "FB_VAL=%~2"
set "FB_KEY=%FB_KEY:(bootloader) =%"
set "FB_KEY=%FB_KEY:(bootloader)=%"
for /f "tokens=* delims= " %%K in ("%FB_KEY%") do set "FB_KEY=%%K"
if /i not "%FB_KEY%"=="%~3" exit /b 0
for /f "tokens=1 delims= " %%V in ("%FB_VAL%") do set "%~4=%%V"
exit /b 0

:run_fb
if /i "%DRY_RUN%"=="true" (
  echo [dry-run] "%FASTBOOT%" %*
  exit /b 0
)
echo + "%FASTBOOT%" %*
call "%FASTBOOT%" %*
exit /b %errorlevel%

:cleanup
if exist "%TMPOUT%" del /f /q "%TMPOUT%" >nul 2>&1
exit /b 0

:ok_end
call :cleanup
if defined PAUSE_AT_END pause
exit /b 0

:fail
call :cleanup
echo.>&2
echo ============================================================ >&2
echo ERROR: El proceso se detuvo. Revisa el mensaje anterior.>&2
echo NO apagues la tablet si el error ocurrio durante el flasheo.>&2
echo ============================================================ >&2
if defined PAUSE_AT_END pause
exit /b 1
