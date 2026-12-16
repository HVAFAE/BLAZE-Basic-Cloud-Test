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
#  prints a report an integrator can photograph or copy/paste. The report ends
#  with an ANALYSIS section that explains, in plain English, what any problem
#  most likely means and what to do about it. The same report is also saved to
#  a text file next to the script.
#
#  This is the editable source. Integrators use run-diagnostics.bat, which is
#  built from this file by source/build-windows-bat.sh.
#
#  Endpoint list source: "BLAZE: Network Requirements" (Hanwha Vision support),
#  https://support.hanwhavision.com/hc/en-001/articles/53117010617235
# =============================================================================
$ScriptVersion = '2026-12-16'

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
#  Each entry has an Id (used by the ANALYSIS section; keep these), a Label
#  (shown in the report) and a Command (PowerShell syntax; normal cmd.exe
#  programs like nslookup work too).
#  Optional FailIf: output that means the test FAILED even if the exit code
#  says OK (Windows nslookup can exit with 0 when the name is not found).
#  Optional OkCodes: extra exit codes that also count as a pass (0 always
#  does), e.g. curl's 52 = "connected, but empty reply".
#  NOTE: use "curl.exe", not "curl" - in Windows PowerShell plain "curl" is a
#  shortcut for a different PowerShell command (Invoke-WebRequest).
#  (Certificate trust is checked in the endpoint table using the Windows
#   certificate store, the same one the BLAZE services use.)
# -----------------------------------------------------------------------------
$Commands = @(
    @{ Id = 'dns';   Label = 'Check DNS resolution';                 Command = "nslookup $Target"
       FailIf = "can't find|Non-existent domain|NXDOMAIN|timed out|timed-out|No response from server" }
    @{ Id = 'tcp';   Label = "Check TCP connectivity to port $Port"; Command = "Test-NetConnection $Target -Port $Port -InformationLevel Detailed" }
    @{ Id = 'https'; Label = 'Test both resolution and HTTPS';       Command = "curl.exe -v -sS --max-time 20 https://$Target/"; OkCodes = @(52) }
    @{ Id = 'tls';   Label = 'Verify TLS handshake';                 Command = "'' | openssl s_client -connect ${Target}:$Port -servername $Target" }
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

# Certificate issuers that belong to firewalls / security products that
# decrypt HTTPS traffic ("SSL inspection"). Hanwha's own certificates come from
# Amazon; other well-known public authorities are listed for the comparison host.
$InspectionRe = 'fortinet|fortigate|sophos|palo ?alto|zscaler|netskope|umbrella|forcepoint|websense|barracuda|watchguard|sonicwall|check ?point|kaspersky|\beset\b|avast|\bavg\b|bitdefender|mcafee|trend ?micro|symantec|blue ?coat|untangle|pfsense|opnsense|squid|smoothwall|lightspeed|goguardian|securly|iboss|menlo|webroot|norton|cyberoam|meraki|sangfor|hillstone|ironport|contentkeeper|gateway ca|cloudflare for teams|proxy|firewall|inspect|\bdpi\b|decrypt'
$PublicCaRe   = 'amazon|digicert|sectigo|usertrust|comodo|let.s encrypt|isrg|globalsign|go ?daddy|starfield|entrust|google trust services|microsoft|baltimore|identrust|certum|quovadis|buypass|ssl\.com|thawte|geotrust|rapidssl|cloudflare|zerossl|harica|actalis|telia|swisssign'

# Facts collected along the way, used by the ANALYSIS section at the end.
$script:R           = @{}     # detailed test results by Id
$script:Ep          = New-Object System.Collections.ArrayList   # endpoint table rows
$script:SvcBad      = @(); $script:SvcMissing = @()
$script:NoGateway   = $false; $script:DnsServers = ''
$script:ProxyFound  = $false; $script:ProxyText = @()
$script:ClockDiff   = $null;  $script:TimeSyncOff = $false
$script:StunRes     = ''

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
    "${env:ProgramFiles(x86)}\OpenSSL\bin",
    "${env:ProgramFiles(x86)}\OpenSSL-Win64\bin",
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
            $script:SvcMissing += $name
            continue
        }
        ' {0,-29} {1,-8} start: {2,-7} runs as: {3}' -f $name, $svc.State, $svc.StartMode, $svc.StartName
        if ($svc.State -eq 'Running') { Add-Result OK "$name : running" }
        else { Add-Result FAIL "$name : $($svc.State) (start it in services.msc)"; $script:SvcBad += "$name ($($svc.State))" }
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
        $script:NoGateway = $true
    }
    foreach ($cfg in $cfgs) {
        ' Adapter  : ' + $cfg.InterfaceAlias
        ' IPv4     : ' + (@($cfg.IPv4Address.IPAddress) -join ', ')
        ' Gateway  : ' + (@($cfg.IPv4DefaultGateway.NextHop) -join ', ')
        $dns = @($cfg.DNSServer | Where-Object { $_.AddressFamily -eq 2 } | ForEach-Object { $_.ServerAddresses }) -join ', '
        ' DNS      : ' + $(if ($dns) { $dns } else { '(none)' })
        if ($dns) { $script:DnsServers = (@($script:DnsServers, $dns) | Where-Object { $_ }) -join ', ' }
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
    if ($winhttp -match 'Proxy Server\(s\)') { $found = $true; $script:ProxyText += 'system (WinHTTP) proxy' }   # English Windows wording

    $ie = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    " User proxy ($env:USERNAME, browser / Internet Options):"
    if ($ie.ProxyEnable -eq 1 -and $ie.ProxyServer) { "   Proxy server: $($ie.ProxyServer)"; $found = $true; $script:ProxyText += "user proxy $($ie.ProxyServer)" }
    else { '   No manual proxy server' }
    if ($ie.AutoConfigURL) { "   Auto-config script: $($ie.AutoConfigURL)"; $found = $true; $script:ProxyText += "auto-config script $($ie.AutoConfigURL)" }

    foreach ($v in 'HTTPS_PROXY', 'HTTP_PROXY', 'ALL_PROXY', 'NO_PROXY') {
        $val = [Environment]::GetEnvironmentVariable($v)
        if ($val) { " Environment variable $v = $val"; if ($v -ne 'NO_PROXY') { $found = $true; $script:ProxyText += "$v=$val" } }
    }

    $script:ProxyFound = $found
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
        $script:TimeSyncOff = $true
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
    $script:ClockDiff = [int][math]::Round($diff)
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
function Hide-Certs($lines) {
    # Replace the long block of certificate data with one line.
    $skip = $false
    foreach ($l in $lines) {
        if ($l -match '-----BEGIN CERTIFICATE-----') { '   [certificate data hidden]'; $skip = $true; continue }
        if ($l -match '-----END CERTIFICATE-----')   { $skip = $false; continue }
        if (-not $skip) { $l }
    }
}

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
            $lines = @(Invoke-Expression "$($c.Command) 2>&1 3>&1" | ForEach-Object {
                if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message }
                elseif ($_ -is [System.Management.Automation.WarningRecord]) { "WARNING: $($_.Message)" }
                else {
                    # Test-NetConnection reports failure in its result, not an exit code.
                    if ($_.PSObject.Properties['TcpTestSucceeded'] -and -not $_.TcpTestSucceeded) { $tcpFailed = $true }
                    $_
                }
            } | Out-String -Stream -Width 200 | Where-Object { $_.Trim() -ne '' })
            Hide-Certs $lines | Write-Output
            $code = $LASTEXITCODE
            if ($tcpFailed) { $code = 1 }
            if ($code -ne 0) { $ok = $false }
            if (-not $ok -and $c.OkCodes -and ($c.OkCodes -contains $code)) { $ok = $true }
            if ($ok -and $c.FailIf -and (($lines -join "`n") -match $c.FailIf)) { $ok = $false }
        }
        catch {
            $lines = @("ERROR: " + $_.Exception.Message)
            Write-Output $lines[0]
            $ok = $false; $code = 'n/a'
        }
        $script:R[$c.Id] = [pscustomobject]@{ Out = ($lines -join "`n"); Code = $code; Pass = $ok }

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
    $r = @{ Dns = '-'; Tcp = '-'; Tls = '-'; Issuer = ''; IssuerFull = ''; TlsErrors = ''; Note = '' }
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
            $r.IssuerFull = $cert.Issuer
            $r.TlsErrors  = $script:TlsErrors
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
        [void]$script:Ep.Add([pscustomobject]@{ Host = $e.Host; Dns = $r.Dns; Tcp = $r.Tcp; Tls = $r.Tls
                                               IssuerFull = $r.IssuerFull; TlsErrors = $r.TlsErrors; MayBeMissing = [bool]$e.MayBeMissing })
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
            $script:StunRes = 'OK'
        } else {
            " Request to ${StunHost}:$StunPort -> NO answer after 3 tries"
            "     -> outbound UDP port $StunPort is probably blocked by a firewall"
            Add-Result FAIL "STUN on UDP $StunPort to $StunHost : no answer (UDP $StunPort blocked?)"
            $script:StunRes = 'NOREPLY'
        }
    } catch {
        " Request to ${StunHost}:$StunPort failed: $($_.Exception.Message)"
        Add-Result FAIL "STUN on UDP $StunPort to $StunHost : $($_.Exception.Message)"
        $script:StunRes = if ($_.Exception.Message -match 'host|resolve|known') { 'NONAME' } else { 'ERROR' }
    } finally { $udp.Close() }
    ' Note: video relay also needs outbound UDP 49152-65535 to the servers'
    '       turn-*-us / -eu / -sg .p2p.platform.hanwhavision.cloud. Those names'
    '       change constantly, so that range cannot be tested here: make sure'
    '       the firewall allows it.'
    ''
}

# ---------------------------------------------------------------- Analysis ----
# Turns the facts collected above into plain-English findings:
# what is wrong, what it most likely means, and what to do about it.
$script:Findings = New-Object System.Collections.ArrayList

function Add-Finding($Level, $Title, $Meaning, $Action) {
    [void]$script:Findings.Add([pscustomobject]@{ Level = $Level; Title = $Title; Meaning = $Meaning; Action = $Action })
}
function Out-Has($Id, $Pattern) { $r = $script:R[$Id]; return [bool]($r -and ($r.Out -match "(?im)$Pattern")) }

function Get-IssuerClass([string]$Issuer) {   # -> inspection | amazon | public | unknown | none
    if (-not $Issuer) { return 'none' }
    if ($Issuer -match $InspectionRe) { return 'inspection' }
    if ($Issuer -match 'amazon')      { return 'amazon' }
    if ($Issuer -match $PublicCaRe)   { return 'public' }
    return 'unknown'
}
function Get-ShortList($Items, $Total = 0) {   # "a, b, c, d (+2 more)"; "all N Hanwha hosts" if all
    $a = @($Items)
    if ($Total -gt 1 -and $a.Count -ge $Total) { return "all $($a.Count) Hanwha hosts" }
    if ($a.Count -le 4) { return ($a -join ', ') }
    return (($a[0..3] -join ', ') + " (+$($a.Count - 4) more)")
}

function Invoke-Analysis {
    $needed = 0; $ok = 0
    $dnsFail = @(); $tcpFail = @(); $hsFail = @(); $inspected = @(); $untrusted = @(); $mismatch = @(); $oddIssuer = @()
    $inspName = ''; $oddName = ''; $genuineName = ''
    $ctlSeen = $false; $ctlDns = $false; $ctlReach = $false; $ctlOk = $false; $ctlCls = 'none'; $targetOk = $false

    # ---- BLAZE services
    if ($script:SvcBad.Count -gt 0) {
        Add-Finding 'PROBLEM' ("BLAZE service not running: " + ($script:SvcBad -join ', ')) `
            'BLAZE cannot connect to the cloud while its services are stopped.' `
            'Start the service in services.msc, and check the Windows Event Viewer (Application log) for why it stopped.'
    }
    if ($script:SvcMissing.Count -ge $BlazeServices.Count) {
        Add-Finding 'WARNING' 'This may not be the BLAZE server' `
            'The BLAZE services are not installed on this PC. Firewall and proxy rules often differ between machines, so these results may not match the BLAZE server.' `
            'Run this script on the BLAZE server itself.'
    } elseif ($script:SvcMissing.Count -gt 0) {
        Add-Finding 'PROBLEM' ("BLAZE service not installed: " + ($script:SvcMissing -join ', ')) `
            'Part of BLAZE is missing on this server, so the cloud connection cannot work.' `
            'Repair or reinstall BLAZE, or contact Hanwha support.'
    }

    # ---- Network and clock
    if ($script:NoGateway) {
        Add-Finding 'PROBLEM' 'No internet gateway configured' `
            'No active network adapter has a default gateway, so this PC cannot reach anything outside the local network.' `
            'Check the network adapter settings (default gateway) of this PC.'
    }
    if ($null -ne $script:ClockDiff) {
        $abs = [math]::Abs($script:ClockDiff); $dir = if ($script:ClockDiff -lt 0) { 'slow' } else { 'fast' }
        if ($abs -gt 300) {
            Add-Finding 'PROBLEM' "The clock on this PC is wrong ($abs seconds $dir)" `
                'Certificates and cloud logins are only valid for set times, so a wrong clock makes secure connections and BLAZE cloud logins fail.' `
                "Set the correct date, time and time zone, and turn on 'Set time automatically'."
        } elseif ($abs -gt 60) {
            Add-Finding 'WARNING' "The clock is $abs seconds $dir" `
                'Not enough to break connections yet, but it may keep drifting.' `
                'Check that Windows time sync is working (w32tm /resync).'
        }
    }
    if ($script:TimeSyncOff) {
        Add-Finding 'WARNING' 'Automatic time sync is not running' `
            'The Windows Time service (W32Time) is stopped, so the clock will drift over time. A wrong clock breaks secure connections.' `
            'Start the Windows Time service, set it to Automatic, and allow NTP (UDP 123) to a time server.'
    }

    # ---- Endpoint table: group hosts by what went wrong
    foreach ($e in $script:Ep) {
        if ($e.Host -notlike '*.hanwhavision.cloud') {      # not Hanwha: used for comparison
            $ctlSeen = $true
            if ($e.Dns -eq 'OK') { $ctlDns = $true }
            if ($e.Dns -eq 'OK' -and $e.Tcp -eq 'OK') { $ctlReach = $true }
            if ($e.Dns -eq 'OK' -and $e.Tcp -eq 'OK' -and $e.Tls -eq 'OK') { $ctlOk = $true }
            $ctlCls = Get-IssuerClass $e.IssuerFull
            continue
        }
        if ($e.Dns -eq 'FAIL') {
            if (-not $e.MayBeMissing) { $needed++; $dnsFail += $e.Host }
            continue
        }
        $needed++
        if ($e.Tcp -eq 'FAIL') { $tcpFail += $e.Host; continue }
        switch (Get-IssuerClass $e.IssuerFull) {
            'none'       { $hsFail += $e.Host }
            'inspection' { $inspected += $e.Host; $inspName = $e.IssuerFull }
            'amazon' {
                if ($e.Tls -eq 'OK') { $ok++; if ($e.Host -eq $Target) { $targetOk = $true } }
                elseif ($e.TlsErrors -match 'NameMismatch') { $mismatch += $e.Host }
                else { $untrusted += $e.Host; $genuineName = $e.IssuerFull }
            }
            default      { $oddIssuer += $e.Host; $oddName = $e.IssuerFull }
        }
    }
    $hanwhaBad = ($dnsFail.Count + $tcpFail.Count + $hsFail.Count + $inspected.Count + $untrusted.Count + $mismatch.Count) -gt 0
    $connBad   = ($dnsFail.Count + $tcpFail.Count + $hsFail.Count) -gt 0     # cannot connect at all
    $elsewhere = if ($ctlReach) { "fonts.gstatic.com (a Google server) can be reached, so the block is specific to Hanwha's servers." }
                 else { 'fonts.gstatic.com (a Google server) cannot be reached either, so this is not specific to Hanwha.' }

    # ---- DNS
    if ($dnsFail.Count -gt 0) {
        if ($dnsFail.Count -ge $needed -and $ctlSeen -and -not $ctlDns) {
            if (Out-Has 'dns' 'timed out|timed-out|no response') {
                Add-Finding 'PROBLEM' 'DNS is not working: the DNS server does not answer' `
                    "No internet names could be looked up, not even fonts.gstatic.com. The DNS server ($script:DnsServers) did not respond." `
                    'Check the DNS server setting and that the network allows DNS (UDP/TCP 53) to it.'
            } else {
                Add-Finding 'PROBLEM' 'DNS is not working for internet names' `
                    "No internet names could be looked up, not even fonts.gstatic.com. The DNS server ($script:DnsServers) is probably internal-only or filtered." `
                    'Make sure this PC uses a DNS server that can resolve internet names.'
            }
        } else {
            Add-Finding 'PROBLEM' "DNS: Hanwha cloud names cannot be found ($($dnsFail.Count) of $needed hosts)" `
                "Not found: $(Get-ShortList $dnsFail $needed). Other names resolve, so a DNS filter is probably blocking Hanwha's domain, or the DNS server has a wrong local entry." `
                'Ask IT to allow *.hanwhavision.cloud on the DNS server / DNS filter.'
        }
    }
    $dnsOut = if ($script:R['dns']) { $script:R['dns'].Out } else { '' }
    $ni = $dnsOut.IndexOf('Name:')
    if ($ni -ge 0) {
        $priv = @([regex]::Matches($dnsOut.Substring($ni), '\b(?:\d{1,3}\.){3}\d{1,3}\b') | ForEach-Object { $_.Value } |
                  Where-Object { $_ -match '^(10\.|127\.|0\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|169\.254\.)' } | Select-Object -Unique)
        if ($priv.Count -gt 0) {
            Add-Finding 'WARNING' "DNS returns a private/blocked address for $Target ($($priv -join ' '))" `
                'The real server is on the internet, but DNS gave a local or blocked address. A DNS filter is probably redirecting the name, or a local entry in the hosts file overrides it.' `
                "Ask IT to check DNS filtering for $Target, and check C:\Windows\System32\drivers\etc\hosts."
        }
    }

    # ---- TCP 443
    if ($tcpFail.Count -gt 0) {
        Add-Finding 'PROBLEM' "Port $Port blocked to $($tcpFail.Count) of $needed Hanwha hosts" `
            "No connection on TCP $Port to: $(Get-ShortList $tcpFail $needed). This almost always means a firewall is blocking them. $elsewhere" `
            "Ask IT to allow outgoing TCP $Port to all hosts in Hanwha's 'BLAZE: Network Requirements' (all *.hanwhavision.cloud). Use rules by name (FQDN): the IP addresses change."
    }

    # ---- TLS / certificates
    if ($hsFail.Count -gt 0) {
        Add-Finding 'PROBLEM' "Secure connection is cut off ($($hsFail.Count) hosts)" `
            "Port $Port connects, but the secure (TLS) handshake fails for: $(Get-ShortList $hsFail $needed). This is typical of a firewall with web filtering or application control blocking these sites by name." `
            "Ask IT to allow these hosts in the firewall's web filter / application control, and to exclude them from HTTPS inspection."
    }
    if ($inspected.Count -gt 0) {
        $scope = if ($ctlCls -eq 'inspection') { 'fonts.gstatic.com is inspected too, so all HTTPS traffic from this PC is being inspected.' }
                 else { "Other sites look normal, so the inspection is applied to Hanwha's servers specifically." }
        Add-Finding 'PROBLEM' 'SSL inspection: a firewall is intercepting Hanwha traffic' `
            "Certificates for $(Get-ShortList $inspected $needed) were issued by '$inspName', a firewall or security product, instead of Amazon (Hanwha's certificate authority). It decrypts and re-checks the traffic; BLAZE's MQTT and WebSocket connections usually break under this. $scope" `
            'Ask IT to exclude *.hanwhavision.cloud from SSL / HTTPS inspection (also called SSL decryption or deep inspection).'
    }
    if ($untrusted.Count -gt 0) {
        Add-Finding 'PROBLEM' 'Genuine Hanwha certificate, but this PC does not trust it' `
            "The certificate for $(Get-ShortList $untrusted $needed) comes from '$genuineName', the normal public authority, but this PC's list of trusted authorities does not include it, usually because the list is out of date. Windows downloads trusted authorities from Windows Update, so this happens when the PC cannot reach Windows Update." `
            'Run Windows Update, and make sure this PC can reach Windows Update (including ctldl.windowsupdate.com, where Windows gets trusted root certificates).'
    }
    if ($mismatch.Count -gt 0) {
        Add-Finding 'PROBLEM' 'Certificate name does not match the server' `
            "The certificate received for $(Get-ShortList $mismatch $needed) was not made for that name. This happens when a firewall intercepts the connection, or when DNS points to the wrong server." `
            'Ask IT to check for SSL inspection or DNS redirection of *.hanwhavision.cloud.'
    }
    if ($oddIssuer.Count -gt 0) {
        Add-Finding 'WARNING' "Unexpected certificate issuer for $($oddIssuer.Count) Hanwha hosts" `
            "Hosts: $(Get-ShortList $oddIssuer $needed). Hanwha's certificates come from Amazon, but these came from '$oddName'. This is often a sign of SSL inspection by a firewall or security software." `
            'Ask IT whether HTTPS inspection is active, and if so to exclude *.hanwhavision.cloud.'
    }

    # ---- Detailed curl test of the messaging server
    if (Out-Has 'https' 'CRYPT_E_NO_REVOCATION_CHECK|CRYPT_E_REVOCATION_OFFLINE|0x80092012|0x80092013') {
        # Repeat the HTTPS request with Windows' revocation check turned off, to confirm the cause.
        $null = & curl.exe -sS -o NUL --max-time 20 --ssl-no-revoke "https://$Target/" 2>&1
        $rc2 = $LASTEXITCODE
        if ($rc2 -eq 0 -or $rc2 -eq 52) {
            Add-Finding 'PROBLEM' 'Certificate revocation check is blocked' `
                "Windows checks whether a certificate has been cancelled ('revoked') by contacting the certificate authority's servers over plain HTTP (port 80). That check could not be completed, so Windows refused the connection. This script repeated the HTTPS request with the check turned off and it then worked, which confirms the cause." `
                "Ask IT to allow this PC to reach certificate revocation servers over HTTP port 80 (addresses such as ocsp.* and crl.* of the certificate authority, e.g. ocsp.rootca1.amazontrust.com)."
        } else {
            Add-Finding 'PROBLEM' 'Certificate revocation check failed' `
                "Windows could not check whether the server's certificate has been cancelled ('revoked'). Even with that check turned off, the HTTPS request still failed (curl error $rc2), so there is a further problem." `
                'Ask IT to allow certificate revocation servers (HTTP port 80) and to check the firewall rules for this server.'
        }
    } elseif ($script:R['https'] -and -not $script:R['https'].Pass -and $targetOk -and $script:R['https'].Code -ne 'n/a') {
        Add-Finding 'PROBLEM' "HTTPS request to $Target failed (curl error $($script:R['https'].Code))" `
            "DNS, port $Port and the certificate all work for this host, but the HTTPS request still failed. See the curl output in the detailed tests; the line starting with 'curl:' gives the reason." `
            'Send this report to Hanwha support or your IT team.'
    }
    if (Out-Has 'https' 'from (127\.0\.0\.1|::1) port') {
        Add-Finding 'WARNING' 'Connections are handled by software on this PC' `
            'curl reports the connection as coming from 127.0.0.1 (this PC itself). Antivirus web protection, a VPN client or a security agent is probably intercepting network traffic.' `
            'Check for such software and, if present, ask IT to exclude *.hanwhavision.cloud from it.'
    }

    # ---- STUN
    switch ($script:StunRes) {
        'NOREPLY' {
            Add-Finding 'PROBLEM' "UDP $StunPort is blocked (live video)" `
                "The STUN server $StunHost did not answer on UDP $StunPort after 3 tries. BLAZE uses this to set up live video through the cloud; without it, remote live video may fail." `
                "Ask IT to allow outgoing UDP $StunPort to $StunHost, and UDP 49152-65535 to the *.p2p.platform.hanwhavision.cloud relay servers."
        }
        'NONAME' {
            Add-Finding 'PROBLEM' 'STUN server name not found in DNS' `
                "$StunHost could not be looked up, so live video setup through the cloud will fail." `
                'Ask IT to allow *.hanwhavision.cloud on the DNS server / DNS filter.'
        }
        'OK' { Add-Finding 'OK' "STUN answered on UDP $StunPort (live video setup works)" '' '' }
    }

    # ---- Proxy
    if ($script:ProxyFound) {
        $pt = if ($script:ProxyText.Count) { $script:ProxyText -join '; ' } else { 'see Proxy settings' }
        if ($hanwhaBad) {
            Add-Finding 'WARNING' 'A proxy is configured, and direct connections fail' `
                "Proxy: $pt. The endpoint tests connect directly. If this network only allows internet access through the proxy, direct connections fail. Windows services such as BLAZE use the system (WinHTTP) proxy, not the browser's." `
                'Check whether BLAZE must use this proxy (netsh winhttp show proxy), and that the proxy allows the BLAZE hosts plus MQTT and WebSocket traffic.'
        } else {
            Add-Finding 'INFO' 'A proxy is configured' `
                "Proxy: $pt. Direct connections work. If BLAZE is set to use the proxy, it must also allow the BLAZE hosts plus MQTT and WebSocket traffic." ''
        }
    }

    # ---- Comparison host and overall
    if ($ctlSeen -and -not $ctlReach -and $connBad) {
        Add-Finding 'PROBLEM' 'General internet access problem' `
            "fonts.gstatic.com (a Google server) fails as well, so this PC's internet access is the problem in general, not only Hanwha's servers." `
            'Check the network connection, default gateway, DNS and proxy settings shown above, and the firewall rules for this PC.'
    } elseif ($ctlSeen -and $ctlOk -and $hanwhaBad -and $ctlCls -ne 'inspection') {
        Add-Finding 'INFO' 'Other internet sites work' `
            "fonts.gstatic.com (a Google server) works, so this PC has internet access and the problem is specific to Hanwha's servers." ''
    }
    if ($needed -gt 0 -and $ok -eq $needed) {
        Add-Finding 'OK' "All $needed Hanwha cloud hosts work" "DNS, port $Port and genuine trusted certificates for every required host." ''
    } elseif ($ok -gt 0) {
        Add-Finding 'OK' "$ok of $needed Hanwha cloud hosts work" '' ''
    }

    # ---- Safety net: something failed but no rule above explained it
    if (@($script:Findings | Where-Object { $_.Level -in 'PROBLEM', 'WARNING' }).Count -eq 0 -and $script:Counts.FAIL -gt 0) {
        Add-Finding 'PROBLEM' 'A check failed for a reason this script does not recognise' `
            'See the [FAIL] lines in the SUMMARY above and the output of those checks.' `
            'Send this whole report to Hanwha support or your IT team.'
    }
}

function Format-Wrapped([string]$Prefix, [string]$Text) {
    # Word-wrap to 79 columns; later lines line up under the text.
    $width = 79 - $Prefix.Length; $pad = ' ' * $Prefix.Length
    $lines = @(); $cur = ''
    foreach ($w in ($Text -split '\s+' | Where-Object { $_ })) {
        if ($cur.Length -eq 0) { $cur = $w }
        elseif (($cur.Length + 1 + $w.Length) -le $width) { $cur += " $w" }
        else { $lines += $cur; $cur = $w }
    }
    if ($cur) { $lines += $cur }
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($i -eq 0) { $Prefix + $lines[0] } else { $pad + $lines[$i] }
    }
}

function Show-Analysis {
    $problems = @($script:Findings | Where-Object { $_.Level -eq 'PROBLEM' }).Count
    $warnings = @($script:Findings | Where-Object { $_.Level -eq 'WARNING' }).Count
    ''
    $Line
    ' ANALYSIS - what the results mean'
    $Line
    if ($problems -eq 0 -and $warnings -eq 0) {
        Format-Wrapped ' ' 'No problems found. This PC can reach the Hanwha cloud and the secure connections work.'
    } else {
        " Found: $problems problem(s), $warnings warning(s). Most important first."
    }
    ''
    $tags = @{ PROBLEM = '[PROBLEM]'; WARNING = '[WARNING]'; INFO = '[ INFO  ]'; OK = '[  OK   ]' }
    foreach ($level in 'PROBLEM', 'WARNING', 'INFO', 'OK') {
        foreach ($f in @($script:Findings | Where-Object { $_.Level -eq $level })) {
            Format-Wrapped " $($tags[$level]) " $f.Title
            $label = if ($level -eq 'OK') { '           Details:       ' } else { '           What it means: ' }
            if ($f.Meaning) { Format-Wrapped $label $f.Meaning }
            if ($f.Action)  { Format-Wrapped '           What to do:    ' $f.Action }
            ''
        }
    }
    $Line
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

    Invoke-Analysis
    Show-Analysis
}

# Show everything on screen AND save a copy to the report file (UTF-8, so it
# reads cleanly when pasted or emailed; Tee-Object would save it as UTF-16).
Invoke-Report | ForEach-Object { $_; Add-Content -Path $ReportFile -Value $_ -Encoding UTF8 }
Write-Output ''
Write-Output "Report saved to: $ReportFile"
