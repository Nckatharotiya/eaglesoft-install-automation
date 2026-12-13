@echo off
setlocal
title Eaglesoft install automation

rem =====================================================================
rem  EDIT THESE TWO LINES. That is all most people need to change.
rem
rem  1) Full path to YOUR Eaglesoft setup .exe (network share or local).
rem     Example: \\YourServer\Share\EaglesoftSetup_21.00.18.exe
set "EAGLESOFT_SETUP_PATH=\\SERVER\Share\EaglesoftSetup_21.00.18.exe"
rem
rem  2) Your Eaglesoft license key.
rem     Leave it BLANK and you will be prompted with hidden input.
rem     Blank is recommended: a key typed here is plain text in this
rem     file, so never share, email or commit the file after filling it.
set "EAGLESOFT_LICENSE_KEY="
rem
rem  Optional: 1 = click Yes if the installer asks to reboot.
rem            0 = do not reboot (default). Reboot yourself after.
set "REBOOT_AFTER_INSTALL=0"
rem =====================================================================

rem Elevate. Use a logged-in account that is a local admin AND can read
rem the setup share - entering a different admin's credentials at the UAC
rem prompt can lose access to the network share.
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting administrator rights...
    powershell.exe -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

if not exist "%~dp0Install-Eaglesoft.ps1" (
    echo Install-Eaglesoft.ps1 must be in the same folder as this .bat.
    pause
    exit /b 1
)

echo.
echo This drives the normal Eaglesoft installer windows for you.
echo It is UI automation, not a silent install.
echo.
echo   - Fresh install only. No repair, upgrade or uninstall.
echo   - Stay logged in, screen unlocked.
echo   - Do not touch the mouse or keyboard until it finishes.
echo   - You need your own valid Eaglesoft license.
echo.
set /p "CONFIRM=Type YES if you accept Patterson's license terms and want to install: "
if /I not "%CONFIRM%"=="YES" (
    echo Cancelled. Nothing was installed.
    pause
    exit /b 1
)

set "REBOOT_SWITCH="
if "%REBOOT_AFTER_INSTALL%"=="1" set "REBOOT_SWITCH=-RebootAfterInstall"

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-Eaglesoft.ps1" -IAcceptPattersonLicense %REBOOT_SWITCH%
set "RESULT=%errorlevel%"
set "EAGLESOFT_LICENSE_KEY="

echo.
if "%RESULT%"=="0" echo Finished. Reboot, then log in to Eaglesoft yourself to confirm it works.
if "%RESULT%"=="2" echo WARNING: wrong install type was detected. Read the message above before using this PC.
if not "%RESULT%"=="0" if not "%RESULT%"=="2" echo Failed with code %RESULT%. Check the log path printed above.
pause
exit /b %RESULT%
