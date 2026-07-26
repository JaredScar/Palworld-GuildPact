@echo off
title GuildPact RCON Bridge
echo.
echo  GuildPact RCON Bridge
echo  =====================
echo  Forwards GuildPact alliance messages to players via RCON.
echo  Close this window to stop the bridge.
echo.

:: Check for config.ini
if not exist "%~dp0config.ini" (
    echo  ERROR: config.ini not found.
    echo  Copy config.ini.example to config.ini and fill in your settings.
    echo.
    pause
    exit /b 1
)

:: Try 'python' first, then 'py' (Windows Store Python launcher)
where python >nul 2>&1
if %errorlevel% == 0 (
    python "%~dp0bridge.py"
) else (
    where py >nul 2>&1
    if %errorlevel% == 0 (
        py "%~dp0bridge.py"
    ) else (
        echo  ERROR: Python not found. Install Python 3.7+ from https://python.org
        echo.
        pause
        exit /b 1
    )
)

pause
