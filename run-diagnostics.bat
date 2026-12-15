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
# =============================================================================
#  run-diagnostics.ps1  (Windows)
#
#  Runs a list of commands and prints the results in a clean, readable report
#  that an integrator can photograph or copy/paste. The same report is also
#  saved to a text file next to this script.
#
#  This is the editable source. Integrators use run-diagnostics.bat, which is
#  built from this file by source/build-windows-bat.sh.
# =============================================================================

# -----------------------------------------------------------------------------
#  SERVER TO TEST  --  change here if the address ever changes
# -----------------------------------------------------------------------------
$Target = 'messaging.platform.hanwhavision.cloud'
$Port   = 443

# -----------------------------------------------------------------------------
#  COMMANDS TO RUN  --  edit this list
#  Each entry has a Label (shown in the report) and a Command (PowerShell
#  syntax; normal cmd.exe programs like nslookup work too).
#  Optional OkCodes: extra exit codes that also count as a pass (0 always
#  does), e.g. curl's 52 = "connected, but empty reply".
#  NOTE: use "curl.exe", not "curl" - in Windows PowerShell plain "curl" is a
#  shortcut for a different PowerShell command (Invoke-WebRequest).
# -----------------------------------------------------------------------------
$Commands = @(
    @{ Label = 'Check DNS resolution';                 Command = "nslookup $Target" }
    @{ Label = "Check TCP connectivity to port $Port"; Command = "Test-NetConnection $Target -Port $Port -InformationLevel Detailed" }
    @{ Label = 'Test both resolution and HTTPS';       Command = "curl.exe -v --max-time 20 https://$Target/"; OkCodes = @(52) }
    @{ Label = 'Verify TLS handshake';                 Command = "'' | openssl s_client -connect ${Target}:$Port -servername $Target" }
)

# -----------------------------------------------------------------------------
#  Nothing below this line normally needs changing
# -----------------------------------------------------------------------------
$Line = '=' * 80
$Sub  = '-' * 80
$ScriptDir  = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$ReportFile = Join-Path $ScriptDir ("diagnostics_{0}_{1}.txt" -f $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd_HHmmss'))

# Places OpenSSL is commonly installed on Windows, in case it's not on PATH.
$OpenSslDirs = @(
    "$env:ProgramFiles\OpenSSL-Win64\bin",
    "$env:ProgramFiles\OpenSSL\bin",
    "${env:ProgramFiles(x86)}\OpenSSL-Win32\bin",
    "$env:ProgramFiles\Git\usr\bin"
)

function Refresh-Path {
    # Reload PATH from the registry so a fresh install is visible in this window.
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user    = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = "$machine;$user"
}

function Find-OpenSsl {
    if (Get-Command openssl -ErrorAction SilentlyContinue) { return $true }
    foreach ($dir in $OpenSslDirs) {
        if (Test-Path (Join-Path $dir 'openssl.exe')) {
            $env:Path = "$dir;$env:Path"   # add for this session only
            return $true
        }
    }
    return $false
}

# Writes status lines to the report and sets $script:OpenSslOk.
# (It does not "return" true/false: in PowerShell everything a function outputs
#  becomes its return value, which would swallow the status lines.)
function Ensure-OpenSsl {
    $script:OpenSslOk = $false
    if (Find-OpenSsl) {
        ' openssl   found: ' + (& openssl version)
        $script:OpenSslOk = $true
        return
    }

    ' openssl   NOT installed - installing now (this can take a minute)...'
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        $log = winget install --id ShiningLight.OpenSSL.Light -e --silent --accept-package-agreements --accept-source-agreements 2>&1 | Out-String
    }
    elseif (Get-Command choco -ErrorAction SilentlyContinue) {
        $log = choco install openssl -y 2>&1 | Out-String
    }
    else {
        ' ERROR: Neither winget nor Chocolatey is available to install OpenSSL.'
        '        Install it manually from https://slproweb.com/products/Win32OpenSSL.html'
        return
    }

    Refresh-Path
    if (Find-OpenSsl) {
        ' openssl   installed: ' + (& openssl version)
        $script:OpenSslOk = $true
    } else {
        ' ERROR: OpenSSL installation failed. Try running this script as Administrator.'
        ' Installer output (last 15 lines):'
        ($log -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 15)
    }
}

function Check-OtherTools {
    # These ship with Windows (curl.exe since Windows 10 version 1803); just report.
    foreach ($t in 'nslookup', 'curl.exe') {
        if (Get-Command $t -ErrorAction SilentlyContinue) { ' {0,-9} found' -f $t }
        else { ' {0,-9} NOT found - the check that uses it will fail' -f $t }
    }
    if (Get-Command Test-NetConnection -ErrorAction SilentlyContinue) { ' Test-NetConnection found' }
    else { ' Test-NetConnection NOT found (needs Windows 8 / Server 2012 or newer)' }
}

function Invoke-Report {
    $os = try { Get-CimInstance Win32_OperatingSystem -ErrorAction Stop } catch { $null }
    $osText = if ($os) { "$($os.Caption) (build $($os.BuildNumber))" } else { [Environment]::OSVersion.VersionString }

    Write-Output $Line
    Write-Output ' DIAGNOSTIC REPORT'
    Write-Output $Line
    Write-Output " Host     : $env:COMPUTERNAME"
    Write-Output " OS       : $osText"
    Write-Output " User     : $env:USERDOMAIN\$env:USERNAME"
    Write-Output (" Date     : " + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz'))
    Write-Output $Line
    Write-Output ''

    Write-Output '[ Required tools check ]'
    Write-Output $Sub
    Ensure-OpenSsl
    Check-OtherTools
    if (-not $script:OpenSslOk) {
        Write-Output ' Continuing anyway; the OpenSSL check will fail.'
    }
    Write-Output ''

    $total = $Commands.Count; $n = 0; $failed = 0; $summary = @()
    foreach ($c in $Commands) {
        $n++
        Write-Output $Line
        Write-Output "[$n/$total] $($c.Label)"
        Write-Output " > $($c.Command)"
        Write-Output $Sub

        $ok = $true; $code = 0
        try {
            $global:LASTEXITCODE = 0
            $tcpFailed = $false
            # Run the command, merging errors and warnings into the output so
            # nothing is hidden, and turning every result into plain text.
            Invoke-Expression "$($c.Command) 2>&1 3>&1" | ForEach-Object {
                if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message }
                elseif ($_ -is [System.Management.Automation.WarningRecord]) { "WARNING: $($_.Message)" }
                else {
                    # Test-NetConnection reports failure in its result, not an exit code.
                    if ($_.PSObject.Properties['TcpTestSucceeded'] -and -not $_.TcpTestSucceeded) { $tcpFailed = $true }
                    $_
                }
            } | Out-String -Stream -Width 200 | Where-Object { $_.Trim() -ne '' } | Write-Output
            $code = $LASTEXITCODE
            if ($tcpFailed) { $code = 1 }
            if ($code -ne 0) { $ok = $false }
            if (-not $ok -and $c.OkCodes -and ($c.OkCodes -contains $code)) { $ok = $true }
        }
        catch {
            Write-Output ("ERROR: " + $_.Exception.Message)
            $ok = $false; $code = 'n/a'
        }

        Write-Output $Sub
        if ($ok) {
            if ($code -eq 0) { Write-Output ' Result: OK (exit code 0)' }
            else { Write-Output " Result: OK (exit code $code is expected for this check)" }
            $summary += "  [ OK ]  $n. $($c.Label)"
        } else {
            Write-Output " Result: FAILED (exit code $code)"
            $summary += "  [FAIL]  $n. $($c.Label) (exit code $code)"
            $failed++
        }
        Write-Output ''
    }

    Write-Output $Line
    Write-Output " SUMMARY: $($total - $failed) of $total commands succeeded"
    Write-Output $Line
    $summary | Write-Output
    Write-Output $Line
}

# Show everything on screen AND save a copy to the report file (UTF-8, so it
# reads cleanly when pasted or emailed; Tee-Object would save it as UTF-16).
Invoke-Report | ForEach-Object { $_; Add-Content -Path $ReportFile -Value $_ -Encoding UTF8 }
Write-Output ''
Write-Output "Report saved to: $ReportFile"
