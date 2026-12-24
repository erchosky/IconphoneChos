@echo off
rem IconphoneChos. Usa el ejecutable en Rust; si no esta, la version anterior en Python.
cd /d "%~dp0"
if exist windows\IconphoneChos.exe (
    windows\IconphoneChos.exe
) else if exist windows\target\release\IconphoneChos.exe (
    windows\target\release\IconphoneChos.exe
) else (
    py -3 -m iconos
)
if errorlevel 1 pause
