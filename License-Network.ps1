#requires -Version 5.1
param([Parameter(Mandatory)][string]$Addresses, [Parameter(Mandatory)][int]$Caller)
$ErrorActionPreference = 'Stop'
$names = @('licensing.mp.microsoft.com','licensing.md.mp.microsoft.com','displaycatalog.mp.microsoft.com',
    'purchase.mp.microsoft.com','storeedgefd.dsx.mp.microsoft.com','slscr.update.microsoft.com','dns.msftncsi.com','login.live.com')
$path = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
$ips = $Addresses.Split(',')
if ($ips.Count -ne $names.Count) { throw '无效的地址列表。' }
$lines = @()
for ($i = 0; $i -lt $names.Count; $i++) {
    $name = $names[$i]
    $ip = $ips[$i]
    if ($ip -eq '-') { continue }
    if ($ip -notmatch '^\d{1,3}(\.\d{1,3}){3}$' -or ([ipaddress]$ip).ToString() -ne $ip) { throw '无效地址。' }
    if ($name -eq 'dns.msftncsi.com') {
        $expected = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\NlaSvc\Parameters\Internet').ActiveDnsProbeContent
        if ($ip -ne $expected) { continue }
    } else {
        $tcp = [Net.Sockets.TcpClient]::new()
        try {
            if (!$tcp.ConnectAsync($ip,443).Wait(4500)) { continue }
            $tcp.ReceiveTimeout = 5000
            $ssl = [Net.Security.SslStream]::new($tcp.GetStream())
            $ssl.AuthenticateAsClient($name)
        } catch { continue } finally { $tcp.Dispose() }
    }
    $lines += "$ip $name"
}
if (!$lines -or !(Get-Process -Id $Caller -ErrorAction SilentlyContinue)) { exit 2 }
$enc = [Text.Encoding]::GetEncoding(28591)
$tag = '# Muse temporary ' + [guid]::NewGuid()
$block = [Environment]::NewLine + (($lines | ForEach-Object { "$_ $tag" }) -join [Environment]::NewLine) + [Environment]::NewLine
$original = $enc.GetString([IO.File]::ReadAllBytes($path))
if ($original.Contains([char]0)) { throw '不支持当前 hosts 编码。' }
foreach ($line in $lines) {
    $domain = [regex]::Escape($line.Split(' ')[1])
    if ($original -match "(?im)^[^#\r\n]*\s$domain(\s|$)") { throw '该域名已有自定义记录，请先检查 hosts。' }
}
try {
    [IO.File]::AppendAllText($path,$block,$enc)
    Clear-DnsClientCache
    for ($i=0; $i -lt 135; $i++) {
        if (!(Get-Process -Id $Caller -ErrorAction SilentlyContinue)) { break }
        if (Get-Process Muse.Root -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -and $_.Responding }) {
            Start-Sleep 8
            break
        }
        Start-Sleep 1
    }
} finally {
    $current = $enc.GetString([IO.File]::ReadAllBytes($path))
    if ($current.Contains($block)) {
        [IO.File]::WriteAllBytes($path,$enc.GetBytes($current.Replace($block,'')))
    }
    Clear-DnsClientCache
    if ($enc.GetString([IO.File]::ReadAllBytes($path)).Contains($tag)) { throw 'hosts 临时条目未还原。' }
}
