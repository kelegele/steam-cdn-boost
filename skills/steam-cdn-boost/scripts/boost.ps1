# steam-cdn-boost - Test Steam CDN edges and pin the fastest to the hosts file.
# Modes:
#   -List                          test only, print recommended hosts entries (no admin needed)
#   -Overrides "d=ip,d=ip" [-Pause] write hosts block directly (self-elevates via UAC)
#   (default, no flags)            test, then write hosts (self-elevates via UAC)
#   -Restore                       restore hosts from backup
param(
    [switch]$List,
    [switch]$Restore,
    [string]$Overrides = '',
    [switch]$Pause,
    [int]$ProbeMB = 2,
    [int]$TopIps = 4
)

$ErrorActionPreference = 'Stop'
$HostsPath  = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$BackupPath = "$HostsPath.steamcdn.bak"
$BeginMark  = '# BEGIN STEAM-CDN-BOOST'
$EndMark    = '# END STEAM-CDN-BOOST'
$LogFile    = Join-Path $env:TEMP 'steam-cdn-boost-result.txt'
$Enc        = [System.Text.Encoding]::Default

$DnsServers = @('223.5.5.5', '119.29.29.29', '114.114.114.114', '8.8.8.8', '1.1.1.1')
$Domains = [ordered]@{
    'client-download.steampowered.com' = 'https://client-download.steampowered.com/client/steam_client_win32'
    'media.steampowered.com'           = 'https://media.steampowered.com/clients/SteamSetup.exe'
    'cdn.akamai.steamstatic.com'       = ''
    'cdn.cloudflare.steamstatic.com'   = ''
    'cdn.steamstatic.com'              = ''
}

function Test-Admin {
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-TcpLatency {
    param([string]$Ip, [int]$Port = 443, [int]$Samples = 3, [int]$TimeoutMs = 800)
    $lats = @()
    for ($i = 0; $i -lt $Samples; $i++) {
        $tcp = New-Object Net.Sockets.TcpClient
        try {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $task = $tcp.ConnectAsync($Ip, $Port)
            if ($task.Wait($TimeoutMs) -and $tcp.Connected) {
                $sw.Stop()
                $lats += $sw.Elapsed.TotalMilliseconds
            }
        } catch {} finally { $tcp.Close() }
    }
    if ($lats.Count -eq 0) { return $null }
    return ($lats | Measure-Object -Average).Average
}

function Test-Speed {
    param([string]$Domain, [string]$Ip, [string]$Url)
    if (-not $Url) { return $null }
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (-not (Test-Path $curl)) { return $null }
    $bytes = $ProbeMB * 1MB
    $out = Join-Path $env:TEMP 'steamcdn_probe.bin'
    try {
        $r = & $curl --resolve "$($Domain):443:$($Ip)" --connect-timeout 4 --max-time 8 `
             -s -r "0-$($bytes-1)" -o $out -w '%{speed_download}' $url 2>$null
        $ec = $LASTEXITCODE
        if (($ec -eq 0 -or $ec -eq 28) -and $r -match '^\d+(\.\d+)?$') {
            return [math]::Round([double]$r / 1MB, 2)
        }
        return $null
    } catch {
        return $null
    } finally {
        Remove-Item $out -ErrorAction SilentlyContinue
    }
}

function Write-HostsBlock {
    param([string]$OverrideStr)
    $lines = @($BeginMark, "# updated $((Get-Date).ToString('yyyy-MM-dd HH:mm'))")
    foreach ($pair in $OverrideStr -split ',') {
        $d, $ip = $pair -split '=', 2
        $lines += "$ip $d"
    }
    $lines += $EndMark
    $orig = [IO.File]::ReadAllText($HostsPath, $Enc)
    if (-not (Test-Path $BackupPath)) { Copy-Item $HostsPath $BackupPath }
    $rx = "(?s)\r?\n?$([regex]::Escape($BeginMark)).*?$([regex]::Escape($EndMark))"
    if ($orig -match $rx) { $orig = $orig -replace $rx, '' }
    $new = $orig.TrimEnd() + "`r`n`r`n" + ($lines -join "`r`n") + "`r`n"
    [IO.File]::WriteAllText($HostsPath, $new, $Enc)
    ipconfig /flushdns | Out-Null
    return $lines
}

# ---------- restore mode ----------
if ($Restore) {
    if (-not (Test-Admin)) {
        try {
            Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Restore')
        } catch { Write-Host 'UAC cancelled.'; }
        exit
    }
    if (Test-Path $BackupPath) {
        Copy-Item $BackupPath $HostsPath -Force
        ipconfig /flushdns | Out-Null
        Write-Host "hosts restored from backup: $BackupPath"
    } else {
        Write-Host 'no backup found, nothing to restore.'
    }
    exit
}

# ---------- direct write mode ----------
if ($Overrides -ne '') {
    if (-not (Test-Admin)) {
        try {
            Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"",
                '-Overrides', "`"$Overrides`"", '-Pause')
        } catch { Write-Host 'UAC cancelled, hosts NOT modified.' }
        exit
    }
    $block = Write-HostsBlock $Overrides
    $msg = @('=== hosts updated ===') + $block + @("backup: $BackupPath", 'RESTART STEAM COMPLETELY (tray -> Exit) to apply DNS change.')
    $msg | ForEach-Object { Write-Host $_ }
    $msg | Out-File $LogFile -Encoding UTF8
    if ($Pause) { Start-Sleep -Seconds 12 }
    exit
}

# ---------- test mode ----------
Write-Host '== Steam CDN Boost =='
Write-Host ''

# 1) resolve candidates per domain
$cand = @{}
$all = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($d in $Domains.Keys) {
    $set = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($s in $DnsServers) {
        try {
            Resolve-DnsName -Name $d -Type A -Server $s -DnsOnly -NoHostsFile -ErrorAction Stop |
                Where-Object { $_.QueryType -eq 'A' -and $_.IPAddress } |
                ForEach-Object { [void]$set.Add($_.IPAddress); [void]$all.Add($_.IPAddress) }
        } catch {}
    }
    $cand[$d] = $set
    Write-Host ("[resolve] {0}  ({1} candidate IPs)" -f $d, $set.Count)
}
Write-Host ''

# 2) tcp latency for all unique IPs
$lat = @{}
$i = 0
Write-Host ("[latency] testing {0} unique IPs (443/tcp, best of 3)..." -f $all.Count)
foreach ($ip in $all) {
    $i++
    $ms = Test-TcpLatency -Ip $ip
    $lat[$ip] = $ms
    $disp = if ($ms) { '{0:N0} ms' -f $ms } else { 'unreachable' }
    Write-Host ("  [{0}/{1}] {2,-16} {3}" -f $i, $all.Count, $ip, $disp)
}
Write-Host ''

# 3) rank per domain: throughput probe among top-latency IPs, fallback to latency
$recommended = [ordered]@{}
$report = @()
foreach ($d in $Domains.Keys) {
    $ips = @($cand[$d] | Where-Object { $lat[$_] } | Sort-Object { $lat[$_] } | Select-Object -First $TopIps)
    if ($ips.Count -eq 0) {
        Write-Host "[warn] no reachable IP found for $d"
        continue
    }
    $url = $Domains[$d]
    $scored = foreach ($ip in $ips) {
        [pscustomobject]@{
            Domain  = $d
            IP      = $ip
            Latency = [math]::Round($lat[$ip], 0)
            MBps    = $null
        }
    }
    if ($url) {
        Write-Host ("[throughput] probing {0} ..." -f $d)
        foreach ($o in $scored) { $o.MBps = Test-Speed -Domain $d -Ip $o.IP -Url $url }
    }
    $ranked = @($scored | Sort-Object -Property @{e = { $_.MBps }; Descending = $true}, @{e = { $_.Latency }; Ascending = $true})
    $best = $ranked[0]
    $recommended[$d] = $best.IP
    $report += $ranked
}

Write-Host ''
Write-Host '== Results =='
$report | Format-Table Domain, IP, Latency, MBps -AutoSize | Out-String | ForEach-Object { Write-Host $_ }

Write-Host '== Recommended hosts entries =='
$recLines = @()
foreach ($d in $recommended.Keys) {
    $recLines += ('{0} {1}' -f $recommended[$d], $d)
    Write-Host $recLines[-1]
}
$recSummary = @('=== test result ===') + $recLines + @('', 'run with -Overrides to apply.')
$report | Format-Table Domain, IP, Latency, MBps -AutoSize | Out-String | Add-Content -Path ([string]$LogFile)
$recSummary | Add-Content -Path ([string]$LogFile) -Encoding UTF8

if (-not $List) {
    $ov = ($recommended.Keys | ForEach-Object { "$_=$($recommended[$_])" }) -join ','
    if (-not (Test-Admin)) {
        Write-Host ''
        Write-Host 'Requesting administrator privileges (UAC prompt) to write hosts...'
        try {
            Start-Process powershell.exe -Verb RunAs -Wait -ArgumentList @(
                '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"",
                '-Overrides', "`"$ov`"", '-Pause')
        } catch { Write-Host 'UAC cancelled, hosts NOT modified.' }
    } else {
        $block = Write-HostsBlock $ov
        $block | ForEach-Object { Write-Host $_ }
        Write-Host 'RESTART STEAM COMPLETELY (tray -> Exit) to apply DNS change.'
    }
}
