@echo off
setlocal
cd /d "%~dp0"
set "REV="
set "BUILT="
for /f %%I in ('git rev-parse HEAD 2^>nul') do set "REV=%%I"
if exist "bridge\build\bridge-revision.txt" set /p BUILT=<"bridge\build\bridge-revision.txt"
if defined REV if "%REV%"=="%BUILT%" if exist "bridge\build\windows\x64\runner\Release\mudra_bridge.exe" goto launch
where flutter >nul 2>nul
if errorlevel 1 (
  echo Flutter not found. Download the prebuilt Windows demo from GitHub Releases.
  pause
  exit /b 1
)
pushd bridge
if not exist windows\CMakeLists.txt call flutter create --platforms=windows --project-name mudra_bridge .
if errorlevel 1 goto fail
call flutter pub get
if errorlevel 1 goto fail
call flutter build windows --release --dart-define=BRIDGE_REVISION=%REV%
if errorlevel 1 goto fail
if defined REV echo %REV%>build\bridge-revision.txt
popd
:launch
start "" "%~dp0bridge\build\windows\x64\runner\Release\mudra_bridge.exe"
exit /b 0
:fail
popd
echo Bridge build failed.
pause
exit /b 1
