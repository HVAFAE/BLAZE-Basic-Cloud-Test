#!/usr/bin/env bash
# Builds ../run-diagnostics.bat: a single self-contained Windows file.
# The top part is a few cmd.exe lines; everything after the marker line is the
# PowerShell script (copied from run-diagnostics.ps1). The cmd part reads the
# .bat file itself, takes the text after the marker, and runs it in PowerShell.
# Edit run-diagnostics.ps1, then re-run this (e.g. in Git Bash) to rebuild.
set -euo pipefail
cd "$(dirname "$0")"

{
cat <<'EOF'
@echo off
REM ==========================================================================
REM  run-diagnostics.bat  (Windows) - self-contained, no other files needed.
REM  Double-click it, or run it from Command Prompt. Use "Run as administrator"
REM  if OpenSSL may need to be installed.
REM  The lines below the marker are PowerShell; this header runs them with the
REM  execution policy bypassed for this one run only.
REM ==========================================================================
cd /d "%~dp0"
set "DIAG_SELF=%~f0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$s = [IO.File]::ReadAllText($env:DIAG_SELF); $m = '#' + '#POWERSHELL-BELOW##'; Invoke-Expression $s.Substring($s.IndexOf($m) + $m.Length)"
echo.
pause
exit /b
##POWERSHELL-BELOW##
EOF
cat run-diagnostics.ps1
} | sed 's/\r\?$/\r/' > ../run-diagnostics.bat

echo "Built run-diagnostics.bat"
