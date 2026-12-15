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
#  Checks whether this BLAZE VMS server can reach the Hanwha Vision cloud, and
#  prints a report an integrator can photograph or copy/paste. The same report
#  is also saved to a text file next to the script.
#
#  This is the editable source. Integrators use run-diagnostics.bat, which is
#  built from this file by source/build-windows-bat.sh.
#
#  Endpoint list source: "BLAZE: Network Requirements" (Hanwha Vision support),
#  https://support.hanwhavision.com/hc/en-001/articles/53117010617235
# =============================================================================
$ScriptVersion = '2026-12-15'

# -----------------------------------------------------------------------------
#  SETTINGS  --  change here if Hanwha's requirements change
# -----------------------------------------------------------------------------
# Main messaging server: gets the detailed step-by-step tests below.
$Target = 'messaging.platform.hanwhavision.cloud'
$Port   = 443

# Windows services that must be running on the BLAZE server.
$BlazeServices = @('BLAZE server service', 'BLAZE CloudConnector Service')
$BlazeWebPort  = 8000     # BLAZE's default port for incoming requests

# Every host BLAZE needs on TCP/TLS 443 (from the Hanwha article above).
# MayBeMissing: this name was not in public DNS when the script was written, so
# a "name not found" result is reported as a warning instead of a failure.
$Endpoints = @(
    @{ Host = 'blaze.hanwhavision.cloud';                   Use = 'BLAZE application' }
    @{ Host = 'blaze.oncloud.hanwhavision.cloud';           Use = 'BLAZE application' }
    @{ Host = 'oncloud.hanwhavision.cloud';                 Use = 'BLAZE application' }
    @{ Host = 'platform.hanwhavision.cloud';                Use = 'Portal application' }
    @{ Host = 'policies.hanwhavision.cloud';                Use = 'Privacy policy / terms' }
    @{ Host = 'api.platform.hanwhavision.cloud';            Use = 'Front-end' }
    @{ Host = 'deviceapi.platform.hanwhavision.cloud';      Use = 'Device' }
    @{ Host = 'auth.platform.hanwhavision.cloud';           Use = 'User authentication' }
    @{ Host = 'cdncvr.platform.hanwhavision.cloud';         Use = 'Static assets / cloud recording' }
    @{ Host = 'static.platform.hanwhavision.cloud';         Use = 'Static assets' }
    @{ Host = 'updates.platform.hanwhavision.cloud';        Use = 'Firmware updates' }
    @{ Host = 'auth-deviceapi.platform.hanwhavision.cloud'; Use = 'Device authentication' }
    @{ Host = 'messaging.platform.hanwhavision.cloud';      Use = 'IoT messaging (MQTTS/WSS)' }
    @{ Host = 'messaging-ext.platform.hanwhavision.cloud';  Use = 'IoT messaging (MQTTS/WSS)' }
    @{ Host = 'messaging-hva.platform.hanwhavision.cloud';  Use = 'IoT messaging - SightMind, HealthPro' }
    @{ Host = 'playback.oncloud.hanwhavision.cloud';        Use = 'OnCloud playback (WSS)'; MayBeMissing = $true }
    @{ Host = 'fonts.gstatic.com';                          Use = 'Application font' }
)

# STUN/TURN control server (UDP).
$StunHost = 'link-secure.platform.hanwhavision.cloud'
$StunPort = 33000

# Server used to compare this PC's clock with.
$ClockHost = 'platform.hanwhavision.cloud'

# -----------------------------------------------------------------------------
#  DETAILED TESTS for the main messaging server  --  edit this list
#  Each entry has a Label (shown in the report) and a Command (PowerShell
#  syntax; normal cmd.exe programs like nslookup work too).
#  Optional OkCodes: extra exit codes that also count as a pass (0 always
#  does), e.g. curl's 52 = "connected, but empty reply".
#  NOTE: use "curl.exe", not "curl" - in Windows PowerShell plain "curl" is a
#  shortcut for a different PowerShell command (Invoke-WebRequest).
#  (Certificate trust is checked in the endpoint table using the Windows
#   certificate store, the same one the BLAZE services use.)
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

$script:Results = New-Object System.Collections.Generic.List[string]
$script:Counts  = @{ OK = 0; WARN = 0; FAIL = 0 }

# Record one line for the summary at the end. Status: OK, WARN or FAIL.
function Add-Result([string]$Status, [string]$Text) {
    $tag = @{ OK = '[ OK ]'; WARN = '[WARN]'; FAIL = '[FAIL]' }[$Status]
    $script:Results.Add("  $tag  $Text")
    $script:Counts[$Status]++
}

function Write-Section([string]$Title) { $Line; " $Title"; $Sub }

# ---------------------------------------------------------------- OpenSSL ----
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

function Test-Tools {
    Write-Section 'Required tools'
    Ensure-OpenSsl
    # These ship with Windows (curl.exe since Windows 10 version 1803); just report.
    foreach ($t in 'nslookup', 'curl.exe') {
        if (Get-Command $t -ErrorAction SilentlyContinue) { ' {0,-9} found' -f $t }
        else { ' {0,-9} NOT found - the check that uses it will fail' -f $t }
    }
    if (Get-Command Test-NetConnection -ErrorAction SilentlyContinue) { ' Test-NetConnection found' }
    else { ' Test-NetConnection NOT found (needs Windows 8 / Server 2012 or newer)' }
    if (-not $script:OpenSslOk) { ' Continuing anyway; the OpenSSL test will fail.' }
    ''
}

# --------------------------------------------------------- BLAZE services ----
function Test-BlazeServices {
    Write-Section 'BLAZE services'
    foreach ($name in $BlazeServices) {
        $svc = Get-CimInstance Win32_Service -Filter "Name='$name' OR DisplayName='$name'" -ErrorAction SilentlyContinue |
               Select-Object -First 1
        if (-not $svc) {
            ' {0,-29} NOT INSTALLED on this PC' -f $name
            Add-Result FAIL "$name : not installed on this PC (run this on the BLAZE server)"
            continue
        }
        ' {0,-29} {1,-8} start: {2,-7} runs as: {3}' -f $name, $svc.State, $svc.StartMode, $svc.StartName
        if ($svc.State -eq 'Running') { Add-Result OK "$name : running" }
        else { Add-Result FAIL "$name : $($svc.State) (start it in services.msc)" }
    }
    if (Get-NetTCPConnection -LocalPort $BlazeWebPort -State Listen -ErrorAction SilentlyContinue) {
        " BLAZE web port $BlazeWebPort         listening"
        Add-Result OK "BLAZE web port $BlazeWebPort is listening"
    } else {
        " BLAZE web port $BlazeWebPort         NOT listening"
        Add-Result WARN "BLAZE web port $BlazeWebPort is not listening (fine if the port was changed)"
    }
    ''
}

# ------------------------------------------------------- Network settings ----
function Show-Network {
    Write-Section 'Network settings'
    $cfgs = Get-NetIPConfiguration -ErrorAction SilentlyContinue |
            Where-Object { $_.IPv4DefaultGateway -and $_.NetAdapter.Status -eq 'Up' }
    if (-not $cfgs) {
        ' No active network adapter with a default gateway was found.'
        Add-Result FAIL 'Network: no active adapter with a default gateway'
    }
    foreach ($cfg in $cfgs) {
        ' Adapter  : ' + $cfg.InterfaceAlias
        ' IPv4     : ' + (@($cfg.IPv4Address.IPAddress) -join ', ')
        ' Gateway  : ' + (@($cfg.IPv4DefaultGateway.NextHop) -join ', ')
        $dns = @($cfg.DNSServer | Where-Object { $_.AddressFamily -eq 2 } | ForEach-Object { $_.ServerAddresses }) -join ', '
        ' DNS      : ' + $(if ($dns) { $dns } else { '(none)' })
    }
    ''
}

# ---------------------------------------------------------- Proxy settings ----
function Test-Proxy {
    Write-Section 'Proxy settings'
    $found = $false

    # WinHTTP is the system-wide proxy that Windows services normally use.
    $winhttp = @(netsh winhttp show proxy 2>&1 | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
    ' System proxy (WinHTTP, used by Windows services):'
    $winhttp | Select-Object -Skip 1 | ForEach-Object { '   ' + $_ }
    if ($winhttp -match 'Proxy Server\(s\)') { $found = $true }   # English Windows wording

    $ie = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    " User proxy ($env:USERNAME, browser / Internet Options):"
    if ($ie.ProxyEnable -eq 1 -and $ie.ProxyServer) { "   Proxy server: $($ie.ProxyServer)"; $found = $true }
    else { '   No manual proxy server' }
    if ($ie.AutoConfigURL) { "   Auto-config script: $($ie.AutoConfigURL)"; $found = $true }

    foreach ($v in 'HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY', 'NO_PROXY') {
        $val = [Environment]::GetEnvironmentVariable($v)
        if ($val) { " Environment variable $v = $val"; if ($v -ne 'NO_PROXY') { $found = $true } }
    }

    if ($found) { Add-Result WARN 'Proxy configured: it must allow the BLAZE hosts plus MQTT and WebSocket traffic' }
    else { ' Result: no proxy configured (direct connection)'; Add-Result OK 'No proxy configured (direct connection)' }
    ''
}

# ------------------------------------------------------------- Clock check ----
function Test-Clock {
    Write-Section 'Clock check (TLS and cloud logins fail if the clock is wrong)'
    $hdr = curl.exe -sI --max-time 15 "https://$ClockHost/" 2>$null |
           Where-Object { $_ -match '^date:' } | Select-Object -First 1
    $local = (Get-Date).ToUniversalTime()
    # Windows Time service keeps the clock in sync; if it is stopped the clock drifts.
    $w32 = Get-Service W32Time -ErrorAction SilentlyContinue
    if ($w32 -and $w32.Status -eq 'Running') {
        $source = "$(w32tm /query /source 2>$null | Select-Object -First 1)".Trim()
        ' Time sync source  : ' + $(if ($source) { $source } else { 'unknown' })
    } else {
        ' Time sync source  : NONE - the Windows Time service (W32Time) is not running'
        Add-Result WARN 'Windows Time service is not running: the clock will drift (start W32Time)'
    }

    $server = $null
    if ($hdr) {
        try {
            $server = [DateTimeOffset]::ParseExact(($hdr -replace '^date:\s*', '').Trim(), 'r',
                      [Globalization.CultureInfo]::InvariantCulture,
                      [Globalization.DateTimeStyles]::AssumeUniversal).UtcDateTime
        } catch { $server = $null }
    }
    if (-not $server) {
        " Could not read the time from $ClockHost."
        Add-Result WARN 'Clock: could not compare with the server time'
        ''; return
    }

    $diff = ($local - $server).TotalSeconds
    $abs  = [math]::Round([math]::Abs($diff))
    $dir  = if ($diff -lt 0) { 'behind' } else { 'ahead of' }
    ' Hanwha server     : {0:yyyy-MM-dd HH:mm:ss} UTC' -f $server
    ' This PC           : {0:yyyy-MM-dd HH:mm:ss} UTC' -f $local
    " Difference        : $abs seconds ($dir the server)"
    if ($abs -le 60)      { Add-Result OK "Clock is within $abs seconds of the server" }
    elseif ($abs -le 300) { Add-Result WARN "Clock is $abs seconds $dir the server: check Windows time sync" }
    else                  { Add-Result FAIL "Clock is $abs seconds $dir the server: fix Windows time sync" }
    ''
}

# --------------------------------------------------- Detailed command tests ----
function Invoke-Commands {
    $total = $Commands.Count; $n = 0
    foreach ($c in $Commands) {
        $n++
        Write-Output $Line
        Write-Output " Detailed test $n/$total : $($c.Label)"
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
            Add-Result OK "$Target : $($c.Label)"
        } else {
            Write-Output " Result: FAILED (exit code $code)"
            Add-Result FAIL "$Target : $($c.Label) (exit code $code)"
        }
        Write-Output ''
    }
}

# ------------------------------------------------------- Endpoint table ----
# Tests one host: DNS lookup, TCP connect, TLS handshake with certificate check
# against the Windows certificate store. Returns a hashtable (no other output).
function Test-Endpoint([string]$HostName, [int]$P) {
    $r = @{ Dns = '-'; Tcp = '-'; Tls = '-'; Issuer = ''; Note = '' }
    try {
        $addr = [Net.Dns]::GetHostAddresses($HostName) |
                Where-Object { $_.AddressFamily -eq 'InterNetwork' } | Select-Object -First 1
        if (-not $addr) { throw 'no IPv4 address' }
        $r.Dns = 'OK'
    } catch { $r.Dns = 'FAIL'; $r.Note = 'name not found in DNS'; return $r }

    $tcp = New-Object Net.Sockets.TcpClient
    try {
        $ar = $tcp.BeginConnect($addr, $P, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne(5000)) {
            $r.Tcp = 'FAIL'; $r.Note = "no answer on port $P within 5 seconds (blocked by a firewall?)"; return $r
        }
        $tcp.EndConnect($ar); $r.Tcp = 'OK'

        $tcp.ReceiveTimeout = 10000; $tcp.SendTimeout = 10000
        $script:TlsErrors = 'None'
        $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false,
                   { param($s, $cert, $chain, $errors) $script:TlsErrors = "$errors"; $true })
        try {
            $ssl.AuthenticateAsClient($HostName, $null, [Security.Authentication.SslProtocols]::Tls12, $false)
            $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2 $ssl.RemoteCertificate
            $r.Issuer = if ($cert.Issuer -match 'CN=([^,]+)') { $Matches[1] } else { $cert.Issuer }
            if ($script:TlsErrors -eq 'None') { $r.Tls = 'OK' }
            else { $r.Tls = 'FAIL'; $r.Note = "certificate not trusted ($($script:TlsErrors)): SSL inspection, or a bad/expired certificate" }
        } catch {
            $r.Tls = 'FAIL'; $r.Note = 'TLS handshake failed or was cut off'
        }
    } catch {
        if ($r.Tcp -eq '-') { $r.Tcp = 'FAIL'; $r.Note = "connection to port $P refused or failed" }
    } finally { $tcp.Close() }
    return $r
}

function Test-Endpoints {
    Write-Section "Hanwha cloud endpoints (TCP $Port / TLS), per Hanwha's BLAZE requirements"
    ' {0,-43} {1,-4} {2,-4} {3,-4} {4}' -f 'Host', 'DNS', 'TCP', 'TLS', 'Certificate issuer'
    $okCount = 0
    foreach ($e in $Endpoints) {
        $r = Test-Endpoint $e.Host $Port
        ' {0,-43} {1,-4} {2,-4} {3,-4} {4}' -f $e.Host, $r.Dns, $r.Tcp, $r.Tls, $r.Issuer
        if ($r.Note) { '     -> ' + $r.Note }

        if ($r.Dns -eq 'OK' -and $r.Tcp -eq 'OK' -and $r.Tls -eq 'OK') {
            if ($e.Host -like '*.hanwhavision.cloud' -and $r.Issuer -notmatch 'Amazon') {
                '     -> unexpected certificate issuer: a firewall/antivirus may be inspecting SSL'
                Add-Result WARN "$($e.Host) : unexpected certificate issuer '$($r.Issuer)' (SSL inspection?)"
            } else { $okCount++ }
        }
        elseif ($r.Dns -eq 'FAIL' -and $e.MayBeMissing) {
            '     -> this name was also missing from public DNS when this script was written;'
            '        it may not be in use yet. Confirm with Hanwha if OnCloud playback fails.'
            Add-Result WARN "$($e.Host) : name not found in DNS (may not be in use)"
        }
        else { Add-Result FAIL "$($e.Host) : $($r.Note)" }
    }
    Add-Result $(if ($okCount -eq $Endpoints.Count) { 'OK' } else { 'WARN' }) ("Cloud endpoints: {0} of {1} fully OK" -f $okCount, $Endpoints.Count)
    ''
}

# ------------------------------------------------------------- STUN test ----
# Sends a STUN "binding request" and waits for the server's answer. The answer
# also says which public IP address the Hanwha cloud sees this site as.
function Test-Stun {
    Write-Section "STUN / TURN (UDP $StunPort, used for live video connections)"
    $udp = New-Object Net.Sockets.UdpClient
    try {
        $udp.Client.ReceiveTimeout = 3000
        $tid = New-Object byte[] 12; (New-Object Random).NextBytes($tid)
        $req = [byte[]](@(0x00, 0x01, 0x00, 0x00, 0x21, 0x12, 0xA4, 0x42) + $tid)
        $resp = $null; $from = $null
        for ($i = 1; $i -le 3 -and -not $resp; $i++) {      # UDP can drop packets: try 3 times
            [void]$udp.Send($req, $req.Length, $StunHost, $StunPort)
            try {
                $ep = New-Object Net.IPEndPoint([Net.IPAddress]::Any, 0)
                $data = $udp.Receive([ref]$ep)
                if ($data.Length -ge 20 -and $data[0] -eq 0x01 -and $data[1] -eq 0x01) { $resp = $data; $from = $ep }
            } catch { }
        }
        if ($resp) {
            " Request to ${StunHost}:$StunPort -> answered by $from"
            # Find XOR-MAPPED-ADDRESS (0x0020) to show this site's public IPv4.
            $pos = 20
            while ($pos + 4 -le $resp.Length) {
                $type = $resp[$pos] * 256 + $resp[$pos + 1]; $len = $resp[$pos + 2] * 256 + $resp[$pos + 3]
                if ($type -eq 0x0020 -and $len -ge 8 -and $resp[$pos + 5] -eq 1) {
                    $ip = '{0}.{1}.{2}.{3}' -f ($resp[$pos + 8] -bxor 0x21), ($resp[$pos + 9] -bxor 0x12),
                                               ($resp[$pos + 10] -bxor 0xA4), ($resp[$pos + 11] -bxor 0x42)
                    " Public IP address the Hanwha cloud sees for this site: $ip"
                }
                $pos += 4 + [math]::Ceiling($len / 4) * 4
            }
            Add-Result OK "STUN on UDP $StunPort to $StunHost answered"
        } else {
            " Request to ${StunHost}:$StunPort -> NO answer after 3 tries"
            "     -> outbound UDP port $StunPort is probably blocked by a firewall"
            Add-Result FAIL "STUN on UDP $StunPort to $StunHost : no answer (UDP $StunPort blocked?)"
        }
    } catch {
        " Request to ${StunHost}:$StunPort failed: $($_.Exception.Message)"
        Add-Result FAIL "STUN on UDP $StunPort to $StunHost : $($_.Exception.Message)"
    } finally { $udp.Close() }
    ' Note: video relay also needs outbound UDP 49152-65535 to the servers'
    '       turn-*-us / -eu / -sg .p2p.platform.hanwhavision.cloud. Those names'
    '       change constantly, so that range cannot be tested here: make sure'
    '       the firewall allows it.'
    ''
}

# ------------------------------------------------------------------ Report ----
function Invoke-Report {
    $os = try { Get-CimInstance Win32_OperatingSystem -ErrorAction Stop } catch { $null }
    $osText = if ($os) { "$($os.Caption) (build $($os.BuildNumber))" } else { [Environment]::OSVersion.VersionString }
    $ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
             Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
             ForEach-Object { $_.IPAddress }) -join ', '

    $Line
    " BLAZE CLOUD CONNECTIVITY REPORT   (script version $ScriptVersion)"
    $Line
    " Host     : $env:COMPUTERNAME"
    " IP       : $ips"
    " OS       : $osText"
    " User     : $env:USERDOMAIN\$env:USERNAME"
    " Date     : " + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz')
    $Line
    ''

    Test-Tools
    Test-BlazeServices
    Show-Network
    Test-Proxy
    Test-Clock
    Invoke-Commands
    Test-Endpoints
    Test-Stun

    $Line
    " SUMMARY: {0} OK, {1} warnings, {2} failed" -f $script:Counts.OK, $script:Counts.WARN, $script:Counts.FAIL
    $Line
    $script:Results
    $Line
}

# Show everything on screen AND save a copy to the report file (UTF-8, so it
# reads cleanly when pasted or emailed; Tee-Object would save it as UTF-16).
Invoke-Report | ForEach-Object { $_; Add-Content -Path $ReportFile -Value $_ -Encoding UTF8 }
Write-Output ''
Write-Output "Report saved to: $ReportFile"
