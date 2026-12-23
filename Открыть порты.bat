@echo off
chcp 65001 >nul
title Project Zomboid - открыть порты
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Open-Ports.ps1"
echo.
pause
