@echo off
setlocal
set "APPDATA=%LOCALAPPDATA%\BallWarPlayable\Profile"
if not exist "%APPDATA%" mkdir "%APPDATA%"
"D:\Godot\4.7.1\Godot_v4.7.1-stable_win64.exe" --path "%~dp0."
