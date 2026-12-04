@echo off
rem shipgo for Windows (CMD) - runs the full bash implementation through Git for Windows.
setlocal
set "SG=%~dp0shipgo.sh"
set "BASHEXE="
for %%P in ("%ProgramFiles%\Git\bin\bash.exe" "%ProgramFiles(x86)%\Git\bin\bash.exe" "%LOCALAPPDATA%\Programs\Git\bin\bash.exe") do (
  if exist %%P if not defined BASHEXE set "BASHEXE=%%~P"
)
if not defined BASHEXE (
  for /f "delims=" %%B in ('where bash 2^>nul') do if not defined BASHEXE set "BASHEXE=%%B"
)
if not defined BASHEXE (
  echo shipgo needs Git for Windows ^(it ships bash^): https://git-scm.com/download/win
  exit /b 1
)
"%BASHEXE%" "%SG%" %*
exit /b %ERRORLEVEL%
