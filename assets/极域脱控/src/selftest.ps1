# 极域脱控 - 免管理员自检（干跑）
# 用临时目录伪造 U 盘根，不注册任务、不启动 JiYuTrainer、不修改本机设置。

[CmdletBinding()]
param([switch]$NoPause)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

$toolRoot = Split-Path -Parent $PSScriptRoot
$results = New-Object 'System.Collections.Generic.List[object]'
$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('JyTuokongSelfTest_' + [guid]::NewGuid().ToString('N'))

function Add-Result {
    param([string]$Name, [bool]$Passed, [string]$Detail = '')
    $results.Add([pscustomobject]@{ Name = $Name; Passed = $Passed; Detail = $Detail }) | Out-Null
    if ($Passed) {
        Write-Host ('[PASS] ' + $Name) -ForegroundColor Green
    } else {
        Write-Host ('[FAIL] ' + $Name + $(if ($Detail) { ' - ' + $Detail } else { '' })) -ForegroundColor Red
    }
}

function Invoke-WatcherDryRun {
    param([string]$SimulatePath, [string]$ConfigFile, [int]$Passes = 1)
    $watchScript = Join-Path $PSScriptRoot 'watch-usb.ps1'
    $logFile = Join-Path $testRoot 'watch.log'
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not [System.IO.File]::Exists($psExe)) { $psExe = (Get-Process -Id $PID).Path }
    $argList = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $watchScript,
        '-DryRun', '-MaxPasses', [string]$Passes,
        '-SimulateRoot', $SimulatePath,
        '-ConfigPath', $ConfigFile,
        '-LogPath', $logFile,
        '-PollMilliseconds', '150'
    )
    $output = & $psExe @argList 2>&1 | Out-String
    return [pscustomobject]@{ Output = $output; ExitCode = $LASTEXITCODE }
}

try {
    $sourceExe = Join-Path $toolRoot 'bin\JiYuTrainer.exe'
    $shaFile = Join-Path $toolRoot 'bin\JiYuTrainer.exe.sha256'
    $sourceMarker = Join-Path $toolRoot $script:ToolMarkerFileName

    # 1. 工具完整性
    $missing = @()
    foreach ($f in @($sourceExe, $shaFile, $sourceMarker, (Join-Path $PSScriptRoot 'watch-usb.ps1'), (Join-Path $PSScriptRoot 'lib.ps1'))) {
        if (-not [System.IO.File]::Exists($f)) { $missing += $f }
    }
    Add-Result '工具文件齐全' ($missing.Count -eq 0) ($missing -join '; ')

    $expectedHash = ''
    if ([System.IO.File]::Exists($shaFile) -and [System.IO.File]::Exists($sourceExe)) {
        $m = [regex]::Match([System.IO.File]::ReadAllText($shaFile), '[0-9A-Fa-f]{64}')
        if ($m.Success) {
            $expectedHash = $m.Value.ToUpperInvariant()
            $actualHash = (Get-FileHash -LiteralPath $sourceExe -Algorithm SHA256).Hash.ToUpperInvariant()
            Add-Result 'JiYuTrainer.exe 与随包 SHA-256 一致' ($actualHash -eq $expectedHash) $actualHash
        } else {
            Add-Result 'JiYuTrainer.exe 与随包 SHA-256 一致' $false '哈希文件格式无效'
        }
    } else {
        Add-Result 'JiYuTrainer.exe 与随包 SHA-256 一致' $false '缺少文件'
    }

    # 2. 伪造 U 盘根
    $fakeDrive = Join-Path $testRoot 'drive'
    $fakeToolDir = Join-Path $fakeDrive '极域脱控'
    $fakeBinDir = Join-Path $fakeToolDir 'bin'
    [void][System.IO.Directory]::CreateDirectory($fakeBinDir)
    $fakeExe = Join-Path $fakeBinDir 'JiYuTrainer.exe'
    $fakeMarker = Join-Path $fakeToolDir '.jyt-tuokong'
    if ([System.IO.File]::Exists($sourceExe)) { Copy-Item -LiteralPath $sourceExe -Destination $fakeExe -Force }
    [System.IO.File]::WriteAllText($fakeMarker, $script:ToolMarkerFormat + "`r`n", (New-Object System.Text.UTF8Encoding($false)))

    $configFile = Join-Path $testRoot 'config.json'
    $configObject = [ordered]@{
        Version            = 1
        Product            = 'JiYuTuokong'
        MarkerRelativePath = '极域脱控\.jyt-tuokong'
        ExeRelativePath    = '极域脱控\bin\JiYuTrainer.exe'
        ApprovedSha256     = $expectedHash
        JiYuTrainerVersion = $script:ToolJiYuVersion
        PollSeconds        = 1
        InstalledUser      = 'selftest'
        InstalledAt        = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ssK')
    }
    [System.IO.File]::WriteAllText($configFile, ($configObject | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding($false)))

    if ([System.IO.File]::Exists($fakeExe) -and $expectedHash) {
        # 3. 正常 U 盘：第一轮应启动，第二轮应被去重
        $r = Invoke-WatcherDryRun -SimulatePath $fakeDrive -ConfigFile $configFile -Passes 2
        $launchCount = ([regex]::Matches($r.Output, 'DRY-RUN WOULD_LAUNCH')).Count
        $dedupeSeen = $r.Output -match 'DRY-RUN SKIP ALREADY_LAUNCHED'
        Add-Result '检测到已批准的 U 盘并只触发一次' (($r.ExitCode -eq 0) -and $launchCount -eq 1 -and $dedupeSeen) ("exit=$($r.ExitCode); launchCount=$launchCount; output=$($r.Output.Trim())")

        # 4. 篡改 exe：必须拒绝
        $bytes = [System.IO.File]::ReadAllBytes($fakeExe)
        $bytes[$bytes.Length - 1] = [byte]($bytes[$bytes.Length - 1] -bxor 0xFF)
        [System.IO.File]::WriteAllBytes($fakeExe, $bytes)
        $r = Invoke-WatcherDryRun -SimulatePath $fakeDrive -ConfigFile $configFile -Passes 1
        $passReject = ($r.Output -match 'DRY-RUN SKIP HASH_MISMATCH') -and ($r.Output -notmatch 'WOULD_LAUNCH')
        Add-Result '篡改 JiYuTrainer.exe 后被拒绝' $passReject ("exit=$($r.ExitCode); output=$($r.Output.Trim())")
        Copy-Item -LiteralPath $sourceExe -Destination $fakeExe -Force

        # 5. exe 缺失
        Remove-Item -LiteralPath $fakeExe -Force
        $r = Invoke-WatcherDryRun -SimulatePath $fakeDrive -ConfigFile $configFile -Passes 1
        $passMissing = ($r.Output -match 'DRY-RUN SKIP EXE_MISSING') -and ($r.Output -notmatch 'WOULD_LAUNCH')
        Add-Result '程序缺失时不启动' $passMissing ("exit=$($r.ExitCode); output=$($r.Output.Trim())")
        Copy-Item -LiteralPath $sourceExe -Destination $fakeExe -Force

        # 6. 标记缺失
        Remove-Item -LiteralPath $fakeMarker -Force
        $r = Invoke-WatcherDryRun -SimulatePath $fakeDrive -ConfigFile $configFile -Passes 1
        $passNoMarker = ($r.Output -notmatch 'WOULD_LAUNCH') -and ($r.Output -match 'DRY-RUN NO_MATCH')
        Add-Result '缺少工具标记的磁盘不触发' $passNoMarker ("exit=$($r.ExitCode); output=$($r.Output.Trim())")
        [System.IO.File]::WriteAllText($fakeMarker, $script:ToolMarkerFormat + "`r`n", (New-Object System.Text.UTF8Encoding($false)))

        # 7. 空根目录
        $emptyDrive = Join-Path $testRoot 'empty'
        [void][System.IO.Directory]::CreateDirectory($emptyDrive)
        $r = Invoke-WatcherDryRun -SimulatePath $emptyDrive -ConfigFile $configFile -Passes 1
        Add-Result '无 U 盘时不触发' (($r.Output -match 'DRY-RUN NO_MATCH') -and ($r.Output -notmatch 'WOULD_LAUNCH')) ("exit=$($r.ExitCode); output=$($r.Output.Trim())")

        # 8. 配置无效时拒绝运行
        $r = Invoke-WatcherDryRun -SimulatePath $fakeDrive -ConfigFile (Join-Path $testRoot 'no-such-config.json') -Passes 1
        Add-Result '配置无效时监视器拒绝运行' (($r.ExitCode -eq 2) -and ($r.Output -match 'CONFIG_INVALID')) ("exit=$($r.ExitCode); output=$($r.Output.Trim())")
    } else {
        Add-Result '干跑场景' $false '缺少可用的 JiYuTrainer.exe 或期望哈希，无法继续'
    }
} catch {
    Add-Result '自检执行' $false $_.Exception.Message
} finally {
    if ([System.IO.Directory]::Exists($testRoot)) {
        for ($i = 0; $i -lt 5 -and [System.IO.Directory]::Exists($testRoot); $i++) {
            try { Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction Stop } catch { Start-Sleep -Milliseconds 300 }
        }
    }
}

$failed = @($results | Where-Object { -not $_.Passed })
Write-Host ''
if ($failed.Count -eq 0) {
    Write-Host ('自检全部通过，共 ' + $results.Count + ' 项。') -ForegroundColor Green
    $code = 0
} else {
    Write-Host ('自检存在失败项: ' + $failed.Count + ' / ' + $results.Count) -ForegroundColor Red
    $code = 1
}
Write-Host '注意：自检只验证检测、校验与去重逻辑，不代表 JiYuTrainer 在你的极域版本上一定生效。'

if (-not $NoPause) {
    Write-Host ''
    try { Read-Host '按回车键关闭' | Out-Null } catch { }
}
exit $code
