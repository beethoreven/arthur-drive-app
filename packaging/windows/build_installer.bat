@echo off
rem Builds the Windows installer of the Arthur Drive app:
rem   1. flutter build windows --release (Google desktop OAuth client from the environment)
rem   2. Inno Setup (ISCC.exe) packs build\windows\x64\runner\Release into dist\ArthurDrive-App-Setup-<version>.exe
rem
rem Environment:
rem   DESKTOP_CLIENT_ID, DESKTOP_CLIENT_SECRET  Google OAuth client of type "Desktop app" (required)
rem   FLUTTER                                   flutter command to use (default: fvm flutter, the version in .fvmrc)
rem
rem Run from anywhere: packaging\windows\build_installer.bat
setlocal
set "SCRIPT_DIR=%~dp0"
pushd "%SCRIPT_DIR%..\.."
if not defined FLUTTER set "FLUTTER=fvm flutter"
if not defined DESKTOP_CLIENT_ID goto no_client
if not defined DESKTOP_CLIENT_SECRET goto no_client

call %FLUTTER% build windows --release --dart-define=DESKTOP_CLIENT_ID=%DESKTOP_CLIENT_ID% --dart-define=DESKTOP_CLIENT_SECRET=%DESKTOP_CLIENT_SECRET%
if errorlevel 1 goto build_failed

set "ISCC="
if exist "%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe" set "ISCC=%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe"
if exist "%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe" set "ISCC=%ProgramFiles(x86)%\Inno Setup 6\ISCC.exe"
if exist "%ProgramFiles%\Inno Setup 6\ISCC.exe" set "ISCC=%ProgramFiles%\Inno Setup 6\ISCC.exe"
if not defined ISCC goto no_iscc
rem The version in the file name comes from the built exe (pubspec.yaml); drop older installers so dist holds only this one.
if exist "%SCRIPT_DIR%dist\ArthurDrive-App-Setup*.exe" del /q "%SCRIPT_DIR%dist\ArthurDrive-App-Setup*.exe"
"%ISCC%" "%SCRIPT_DIR%installer.iss"
if errorlevel 1 goto iscc_failed
for %%F in ("%SCRIPT_DIR%dist\ArthurDrive-App-Setup-*.exe") do echo Installer: %%~fF
popd
exit /b 0

:no_client
echo Set DESKTOP_CLIENT_ID and DESKTOP_CLIENT_SECRET (Google OAuth client of type "Desktop app") first.
popd
exit /b 1
:build_failed
echo flutter build windows failed.
popd
exit /b 1
:no_iscc
echo Cannot find ISCC.exe - install Inno Setup 6 first (winget install --id JRSoftware.InnoSetup)
popd
exit /b 1
:iscc_failed
echo ISCC failed.
popd
exit /b 1
