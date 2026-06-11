@echo off
title AMA Messenger - server
cd /d "%~dp0"

set "NODE_EXE="
call :find_node

if not defined NODE_EXE (
  echo Node.js was not found.
  echo Install Node.js from https://nodejs.org and try again.
  pause
  exit /b 1
)

call :require_file "client\node_modules\typescript\bin\tsc" "Client dependencies are missing."
if errorlevel 1 exit /b 1

call :require_file "client\node_modules\vite\bin\vite.js" "Client dependencies are missing."
if errorlevel 1 exit /b 1

call :require_file "server\node_modules\typescript\bin\tsc" "Server dependencies are missing."
if errorlevel 1 exit /b 1

call :require_file "server\node_modules\prisma\build\index.js" "Prisma dependencies are missing."
if errorlevel 1 exit /b 1

call :require_file "scripts\keep-alive.mjs" "Server runner is missing."
if errorlevel 1 exit /b 1

if /i "%~1"=="--self-test" (
  echo AMA start script self-test passed
  echo Node: "%NODE_EXE%"
  exit /b 0
)

set "BUILD_ONLY=0"
if /i "%~1"=="--build-test" set "BUILD_ONLY=1"

echo AMA Messenger server
echo Node: "%NODE_EXE%"
echo Site: http://localhost:3001
echo Keep this window open while the server is running.
echo.

echo [1/5] Building client TypeScript...
pushd client
"%NODE_EXE%" "node_modules\typescript\bin\tsc" -b
if errorlevel 1 (
  popd
  goto build_failed
)
popd

echo.
echo [2/5] Building client assets...
pushd client
"%NODE_EXE%" "node_modules\vite\bin\vite.js" build
if errorlevel 1 (
  popd
  goto build_failed
)
popd

echo.
echo [3/5] Updating Prisma client and database...
pushd server
"%NODE_EXE%" "node_modules\prisma\build\index.js" generate
if errorlevel 1 (
  popd
  goto build_failed
)
"%NODE_EXE%" "node_modules\prisma\build\index.js" db push
if errorlevel 1 (
  popd
  goto build_failed
)
popd

echo.
echo [4/5] Building server...
pushd server
"%NODE_EXE%" "node_modules\typescript\bin\tsc"
if errorlevel 1 (
  popd
  goto build_failed
)
popd

if "%BUILD_ONLY%"=="1" (
  echo.
  echo Build test passed.
  exit /b 0
)

echo.
echo [5/5] Starting server with keep-alive...
"%NODE_EXE%" "scripts\keep-alive.mjs"
set "EXIT_CODE=%ERRORLEVEL%"
echo.
echo Server process stopped with code %EXIT_CODE%.
pause
exit /b %EXIT_CODE%

:build_failed
echo.
echo Build failed. Check the messages above.
pause
exit /b 1

:require_file
if exist "%~1" exit /b 0
echo %~2
echo Missing file: %~1
echo Run project setup before starting the server.
pause
exit /b 1

:find_node
if exist "%ProgramFiles%\nodejs\node.exe" (
  set "NODE_EXE=%ProgramFiles%\nodejs\node.exe"
  exit /b 0
)

if exist "%ProgramFiles(x86)%\nodejs\node.exe" (
  set "NODE_EXE=%ProgramFiles(x86)%\nodejs\node.exe"
  exit /b 0
)

if exist "%LocalAppData%\Programs\nodejs\node.exe" (
  set "NODE_EXE=%LocalAppData%\Programs\nodejs\node.exe"
  exit /b 0
)

if exist "%USERPROFILE%\.cache\codex-runtimes\codex-primary-runtime\dependencies\node\bin\node.exe" (
  set "NODE_EXE=%USERPROFILE%\.cache\codex-runtimes\codex-primary-runtime\dependencies\node\bin\node.exe"
  exit /b 0
)

where node >nul 2>&1
if errorlevel 1 exit /b 0

for /f "delims=" %%N in ('where node 2^>nul') do (
  if not defined NODE_EXE set "NODE_EXE=%%N"
)

exit /b 0
