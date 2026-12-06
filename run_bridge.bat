@echo off
setlocal
cd /d "%~dp0"
if exist "bridge\build\windows\x64\runner\Release\mudra_bridge.exe" goto launch
where flutter >nul 2>nul
if errorlevel 1 (
  echo Flutter not found. Download the prebuilt Windows bridge from GitHub Actions.
  pause
  exit /b 1
)
pushd bridge
if not exist windows\CMakeLists.txt call flutter create --platforms=windows --project-name mudra_bridge .
if errorlevel 1 goto fail
call flutter pub get
if errorlevel 1 goto fail
call flutter build windows --release
if errorlevel 1 goto fail
popd
:launch
start "" "%~dp0bridge\build\windows\x64\runner\Release\mudra_bridge.exe"
exit /b 0
:fail
popd
echo Bridge build failed.
pause
exit /b 1
