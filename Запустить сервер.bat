@echo off
chcp 65001 >nul
title Project Zomboid — меню сервера
powershell -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0PZ-Menu.ps1"
echo.
pause
