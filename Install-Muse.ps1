#requires -Version 5.1
param([string]$PackagePath, [switch]$CheckOnly, [switch]$NoLaunch)
$ErrorActionPreference = 'Stop'
$family = 'Facebook.Muse_8xx8rvfyw5nnt'
$publisher = 'CN=6E08453F-9BA7-4311-999C-D22FBA2FB1B8'

function Get-MusePackage {
    $app = Get-AppxPackage -Name Facebook.Muse
    if ($app -and ($app.PackageFamilyName -ne $family -or $app.SignatureKind -ne 'Store' -or $app.Status -ne 'Ok')) {
        throw '已安装的 Muse 身份或状态异常，请在 Microsoft Store 检查更新。'
    }
    return $app
}

function Test-MuseBundle([string]$Path) {
    $file = Get-Item -LiteralPath $Path
    if ($file.Extension -ne '.msixbundle') { throw '需要完整的 .msixbundle，不能使用商店引导 EXE。' }
    $sig = Get-AuthenticodeSignature -LiteralPath $file.FullName
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -ne $publisher) {
        throw "签名校验失败或发布者不符 ($($sig.Status))，已停止。"
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($file.FullName)
    try {
        $reader = [IO.StreamReader]::new($zip.GetEntry('AppxMetadata/AppxBundleManifest.xml').Open())
        try { [xml]$xml = $reader.ReadToEnd() } finally { $reader.Dispose() }
    } finally { $zip.Dispose() }
    $id = $xml.Bundle.Identity
    if ($id.Name -ne 'Facebook.Muse' -or $id.Publisher -ne $publisher) { throw '包身份不符。' }
    $arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
    if ($arch -eq 'AMD64') { $arch = 'x64' }
    if (!($xml.Bundle.Packages.Package | Where-Object { $_.Type -eq 'application' -and $_.Architecture -eq $arch })) {
        throw "此包不支持当前架构 $arch"
    }
    $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
    if ($id.Version -eq '6.36.100.0' -and $hash -ne '8832E08475288B6AB9A06D132E7F73F9E7E13BCB93DBEB3ADCBA517FDB54CDE2') {
        throw '与已验证的 6.36.100.0 文件哈希不符。'
    }
    Write-Host "已验证 $($id.Name) $($id.Version) $arch  SHA256 $hash"
}

function Get-Runtime {
    Get-AppxPackage Microsoft.WindowsAppRuntime.2 | Where-Object {
        $_.Architecture -eq 'X64' -and [version]$_.Version -ge [version]'2.5.1.0' -and $_.Status -eq 'Ok'
    }
}

function Get-WebView {
    foreach ($root in 'HKLM:\SOFTWARE\WOW6432Node','HKCU:\SOFTWARE') {
        $key = "$root\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}"
        $ver = (Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).pv
        if ($ver -and $ver -ne '0.0.0.0') { return $ver }
    }
}

function Install-Dependency($Name, $Options) {
    Write-Host "正在安装 $Name，解压和注册需要一些时间，请勿关窗…"
    $file = Join-Path $work $Name
    $sig = Get-AuthenticodeSignature -LiteralPath $file
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notlike 'CN=Microsoft Corporation, O=Microsoft Corporation,*') {
        throw "微软组件 $Name 签名验证失败 ($($sig.Status))，请检查系统时间、根证书和网络。"
    }
    $proc = Start-Process -FilePath $file -ArgumentList $Options -Wait -PassThru -WindowStyle Hidden
    Write-Host "$Name 安装程序退出码 $($proc.ExitCode)"
}

function Get-Files($Flags) {
    $archive = Join-Path $PSScriptRoot 'python-3.12.10-embed-amd64.zip'
    if (!(Test-Path -LiteralPath $archive)) {
        Write-Host '源码版首次运行，正在临时下载 Python 便携运行环境…'
        $archive = Join-Path $work 'python.zip'
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $wc = [Net.WebClient]::new()
        try { $wc.DownloadFile('https://www.python.org/ftp/python/3.12.10/python-3.12.10-embed-amd64.zip', $archive) }
        finally { $wc.Dispose() }
    }
    if ((Get-FileHash -LiteralPath $archive).Hash -ne '4ACBED6DD1C744B0376E3B1CF57CE906F9DC9E95E68824584C8099A63025A3C3') {
        throw '便携运行环境校验失败，请重新下载完整 ZIP。'
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::ExtractToDirectory($archive, "$work\py")
    if (!$Flags.Count) { return }
    & "$work\py\python.exe" -I "$PSScriptRoot\download.py" $work @Flags
    if ($LASTEXITCODE -ne 0) { throw '下载失败。请确认系统代理可连接微软服务，切换网络或节点后重新双击。' }
}

function Start-LicenseNetwork {
    $hostName = 'licensing.mp.microsoft.com'
    try {
        if (!([Net.Dns]::GetHostAddresses($hostName).IPAddressToString -match '^198\.1[89]\.')) { return }
        $tcp = [Net.Sockets.TcpClient]::new()
        try {
            if ($tcp.ConnectAsync($hostName,443).Wait(3500)) {
                $tcp.ReceiveTimeout = 4000
                $ssl = [Net.Security.SslStream]::new($tcp.GetStream())
                $ssl.AuthenticateAsClient($hostName)
                return
            }
        } finally { $tcp.Dispose() }
    } catch {}
    Write-Host '微软许可服务连接失败，正在检查代理解析…'
    if (!$script:work) {
        $script:work = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('Muse-' + [guid]::NewGuid()))).FullName
        Get-Files -Flags @()
    }
    $ips = & "$work\py\python.exe" -I "$PSScriptRoot\download.py" $work --license-network
    if ($LASTEXITCODE -or $ips -notmatch '^[0-9.,-]+$' -or $ips -notmatch '\d') { return }
    Write-Host '将请求管理员确认，临时写入微软商店、登录和联网检测域名，完成后自动恢复 hosts。'
    $scriptPath = Join-Path $PSScriptRoot 'License-Network.ps1'
    $arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Addresses "{1}" -Caller {2}' -f $scriptPath,$ips,$PID
    try {
        $net = Start-Process -FilePath "$PSHOME\powershell.exe" -ArgumentList $arguments -WindowStyle Hidden -Verb RunAs -PassThru
    } catch {
        Write-Warning '没有启动管理员网络助手，将继续尝试直接启动。'
        return
    }
    $null = $net.Handle
    for ($j=0;$j -lt 55 -and !$net.HasExited;$j++) {
        Start-Sleep 1
        if ([Net.Dns]::GetHostAddresses($hostName).IPAddressToString -contains $ips.Split(',')[0]) { break }
    }
    return $net
}
$network = $null
$work = $null
try {
    Write-Host '[1/4] 检查 Windows 和当前用户的 Muse…'
    if (![Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64' -or [Environment]::OSVersion.Version.Build -lt 19041) {
        throw '请在 Windows 10 2004 或更高版本的 x64 系统运行。'
    }
    if (!$PackagePath) {
        $local = Join-Path $PSScriptRoot 'Muse.msixbundle'
        if (Test-Path -LiteralPath $local) { $PackagePath = $local }
    }
    if ($PackagePath) { Test-MuseBundle $PackagePath }
    $app = Get-MusePackage
    $alreadyInstalled = [bool]$app
    if ($app) { Write-Host "已安装 Muse $($app.Version)，跳过重复安装。" }
    $flags = @()
    if (!(Get-Runtime)) { $flags += '--runtime' }
    if (!(Get-WebView)) { $flags += '--webview' }
    if (!$app -and !$PackagePath) { $flags += '--muse' }
    if ($CheckOnly) { Write-Host "待下载项目 $flags"; exit 0 }
    if (!$flags.Count) { Write-Host '[2/4] 无需下载组件。' }
    if ($flags.Count) {
        $work = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ('Muse-' + [guid]::NewGuid()))).FullName
        Write-Host "[2/4] 正在从微软获取缺少的组件 $flags，网络较慢时请稍候…"
        Get-Files $flags
        if ($flags -contains '--muse') {
            $PackagePath = Join-Path $work 'Muse.msixbundle'
            Test-MuseBundle $PackagePath
        }
    }
    Write-Host '[3/4] 检查并安装组件…'
    if ($flags -contains '--runtime') {
        Install-Dependency 'runtime.exe' '--quiet'
        if (!(Get-Runtime)) { throw 'Windows App Runtime 2 安装失败，请查看 README。' }
    }
    if ($flags -contains '--webview') {
        Install-Dependency 'web.exe' '/silent /install'
        if (!(Get-WebView)) { throw 'WebView2 安装失败，请查看 README。' }
    }
    if (!$app) {
        Add-AppxPackage -Path (Get-Item -LiteralPath $PackagePath).FullName
        $app = Get-MusePackage
        if (!$app) { throw '未检测到安装成功，请查看系统部署提示。' }
        Write-Host "安装成功 Muse $($app.Version)"
    }
    if ($NoLaunch) { exit 0 }
    Write-Host '[4/4] 检查 Muse 窗口，首次启动需要联网获取许可…'
    function Get-MuseWindow {
        Get-Process -Name Muse.Root -ErrorAction SilentlyContinue | Where-Object {
            $_.MainWindowHandle -ne 0 -and $_.Responding -and $_.Path -like "$($app.InstallLocation)\*"
        }
    }
    if (!(Get-MuseWindow)) {
        $started = Get-Date
        if (!$alreadyInstalled) { $network = Start-LicenseNetwork }
        Start-Process explorer.exe -ArgumentList "shell:AppsFolder\$family!App"
        for ($i = 0; $i -lt 100 -and !(Get-MuseWindow); $i++) {
            Start-Sleep 1
            if ($i % 5 -eq 4) {
                $crash = Get-WinEvent -FilterHashtable @{LogName='Application'; Id=1000,1023; Level=2} -MaxEvents 30 -ErrorAction SilentlyContinue |
                    Where-Object { $_.TimeCreated -ge $started -and $_.Message -match 'Muse\.Root\.exe' }
                if ($crash) {
                    if ($crash.Message -match '0x80131506') { throw 'Muse 内置 .NET 运行时崩溃 (0x80131506)。请检查 Windows 更新，重启后再试。' }
                    throw 'Muse 启动后异常退出，请查看事件查看器中的应用程序错误。'
                }
            }
            if ($alreadyInstalled -and $i -eq 14 -and !(Get-MuseWindow)) {
                $network = Start-LicenseNetwork
                if ($network) { Start-Process explorer.exe -ArgumentList "shell:AppsFolder\$family!App" }
            }
            if ($i -in 29,59,89) { Write-Host '仍在等待 Windows 许可和应用窗口…' }
        }
    }
    if (!(Get-MuseWindow)) { throw '已安装，暂未检测到响应窗口。请查看 README.md 的许可排查步骤。' }
    Start-Sleep 4
    if (!(Get-MuseWindow)) { throw 'Muse 启动后退出，请检查微软许可服务和网络。' }
    Write-Host '已检测到 Muse 窗口响应。'
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
} finally {
    if ($network) {
        Write-Host '正在等待网络助手还原 hosts，请勿关闭窗口…'
        if (!$network.WaitForExit(160000) -or $network.ExitCode -ne 0) { Write-Warning '临时网络处理未正常完成，请检查 hosts 中的 Muse temporary 标记。' }
        else { Write-Host '临时网络处理已结束。' }
    }
    if ($work -and (Split-Path $work -Leaf) -match '^Muse-[0-9a-f-]{36}$' -and
        (Split-Path $work -Parent) -eq [IO.Path]::GetTempPath().TrimEnd('\')) {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
}
