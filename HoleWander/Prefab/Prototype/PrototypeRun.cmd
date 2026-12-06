@echo off
rem Optional same-machine graphical two-window launcher. Pass Godot executable as first argument.
setlocal
set "GODOT=%~1"
if not defined GODOT set "GODOT=C:\Godot\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64.exe"
if not exist "%GODOT%" (
  echo Pass the full path of your Godot GUI executable.
  exit /b 1
)
for %%P in ("%~dp0..\..") do set "PROJECT=%%~fP"
start "HoleWander Host" "%GODOT%" --path "%PROJECT%" --position 40,90 --resolution 900x540
start "HoleWander Guest" "%GODOT%" --path "%PROJECT%" --position 980,90 --resolution 900x540
