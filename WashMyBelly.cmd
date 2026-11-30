@echo off
rem WashMyBelly CLI - abre o menu. Nao precisa instalar nada: usa o PowerShell que ja vem no Windows.
chcp 65001 >nul
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0wmb.ps1" %*
