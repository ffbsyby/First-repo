# 极域脱控 - 一次性安装：注册登录触发的 U 盘监视计划任务
# 必须从非系统盘（U 盘）上的工具副本运行，并且当前登录账户本身是管理员。

[CmdletBinding()]
param([switch]$NoPause)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

function Exit-WithError {
    param([string]$Message)
    Write-Host ''
    Write-Host ('[错误] ' + $Message) -ForegroundColor Red
    if (-not $NoPause) {
        try { Read-Host '按回车键退出' | Out-Null } catch { }
    }
    exit 1
}

function Wait-Close {
    if (-not $NoPause) {
        Write-Host ''
        try { Read-Host '按回车键关闭' | Out-Null } catch { }
    }
}

if (-not (Test-ToolIsAdmin)) {
    Write-Host '需要管理员权限，正在请求提升...'
    try {
        Invoke-ToolElevateSelf
        exit 0
    } catch {
        Exit-WithError '未获得管理员权限或已取消 UAC。自动触发必须在当前登录账户为管理员的条件下安装。'
    }
}

try {
    $toolRoot = [System.IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
    if ($toolRoot -notmatch '^[A-Za-z]:\\$') {
        # 保留驱动器根（如 E:\）的尾随反斜杠，支持把工具内容直接放在 U 盘根目录
        $toolRoot = $toolRoot.TrimEnd('\')
    }
    $sourceMarker = Join-Path $toolRoot $script:ToolMarkerFileName
    $sourceExe = Join-Path $toolRoot 'bin\JiYuTrainer.exe'
    $shaFile = Join-Path $toolRoot 'bin\JiYuTrainer.exe.sha256'
    $watchSource = Join-Path $PSScriptRoot 'watch-usb.ps1'
    $libSource = Join-Path $PSScriptRoot 'lib.ps1'

    foreach ($required in @($sourceMarker, $sourceExe, $shaFile, $watchSource, $libSource)) {
        if (-not [System.IO.File]::Exists($required)) {
            Exit-WithError ('工具文件不完整，缺少: ' + $required)
        }
    }

    if (([System.IO.File]::ReadAllText($sourceMarker)).Trim() -ne $script:ToolMarkerFormat) {
        Exit-WithError '工具标记文件 .jyt-tuokong 无效，工具文件可能已损坏。'
    }

    $shaText = [System.IO.File]::ReadAllText($shaFile)
    $m = [regex]::Match($shaText, '[0-9A-Fa-f]{64}')
    if (-not $m.Success) {
        Exit-WithError 'bin\JiYuTrainer.exe.sha256 格式无效。'
    }
    $expectedHash = $m.Value.ToUpperInvariant()
    $actualHash = (Get-FileHash -LiteralPath $sourceExe -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($actualHash -ne $expectedHash) {
        Exit-WithError ('JiYuTrainer.exe 的 SHA-256 与随包记录不一致，已停止安装。' + "`r`n期望: $expectedHash`r`n实际: $actualHash")
    }

    $driveRoot = [System.IO.Path]::GetPathRoot($toolRoot)
    if ($driveRoot -notmatch '^[A-Za-z]:\\$') {
        Exit-WithError '请先把整个“极域脱控”文件夹复制到 U 盘根目录，再从该 U 盘副本运行安装。'
    }
    $systemRoot = [System.IO.Path]::GetPathRoot($env:SystemRoot)
    if ($driveRoot -ieq $systemRoot) {
        Exit-WithError '自动触发只监视 U 盘/非系统盘，不能在系统盘副本上安装。请把工具文件夹复制到 U 盘后，从 U 盘运行本安装脚本。'
    }

    $toolRel = $toolRoot.Substring($driveRoot.Length).Trim('\')
    if ($toolRel) {
        $markerRel = $toolRel + '\' + $script:ToolMarkerFileName
        $exeRel = $toolRel + '\bin\JiYuTrainer.exe'
    } else {
        $markerRel = $script:ToolMarkerFileName
        $exeRel = 'bin\JiYuTrainer.exe'
    }

    $currentUser = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name

    # 若通过“另一个管理员账户”完成 UAC，任务会绑定到提权账户，当前桌面账户登录时永远不会触发。
    $interactiveUser = $null
    try {
        $interactiveUser = (Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop).UserName
    } catch {
        $interactiveUser = $null
    }
    if ($interactiveUser) {
        # 只比较账户短名，避免 DOMAIN\user 与 user@domain 等格式差异导致误判。
        $interactiveLeaf = ($interactiveUser -split '\\')[-1]
        $currentLeaf = ($currentUser -split '\\')[-1]
        if ($interactiveLeaf -and $currentLeaf -and ($interactiveLeaf -ine $currentLeaf)) {
            Exit-WithError ('检测到使用了另一个管理员账户提权（桌面账户: ' + $interactiveUser + '，提权账户: ' + $currentUser + '）。自动触发只能绑定到安装时的身份，请改用当前登录的管理员账户直接运行安装；否则请使用手动启动方式。')
        }
    }

    $programDir = $script:ToolProgramDir
    $watchTarget = Join-Path $programDir 'watch-usb.ps1'
    $libTarget = Join-Path $programDir 'lib.ps1'

    Write-Host '停止旧的监视器实例（如有）...'
    Stop-ToolWatcher

    try {
        [void][System.IO.Directory]::CreateDirectory($programDir)
    } catch {
        Exit-WithError ('无法创建 ' + $programDir + ': ' + $_.Exception.Message)
    }

    try {
        Copy-Item -LiteralPath $watchSource -Destination $watchTarget -Force -ErrorAction Stop
        Copy-Item -LiteralPath $libSource -Destination $libTarget -Force -ErrorAction Stop
    } catch {
        Exit-WithError ('复制监视器脚本失败: ' + $_.Exception.Message)
    }

    $config = [ordered]@{
        Version           = 1
        Product           = 'JiYuTuokong'
        MarkerRelativePath = $markerRel
        ExeRelativePath   = $exeRel
        ApprovedSha256    = $actualHash
        JiYuTrainerVersion = $script:ToolJiYuVersion
        PollSeconds       = 2
        InstalledUser     = $currentUser
        InstalledAt       = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ssK')
    }
    $json = ($config | ConvertTo-Json -Depth 4)
    try {
        [System.IO.File]::WriteAllText($script:ToolConfigPath, $json + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
    } catch {
        Exit-WithError ('写入配置失败: ' + $_.Exception.Message)
    }

    # 收紧 ACL：只有本机管理员/SYSTEM 可写，普通用户只读，防止标准用户篡改监视器或已批准哈希。
    try {
        $icaclsOut = & icacls.exe $programDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' /T /C 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) { throw $icaclsOut }
    } catch {
        Exit-WithError ('设置目录权限失败，已停止安装: ' + $_.Exception.Message)
    }

    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not [System.IO.File]::Exists($psExe)) { $psExe = (Get-Process -Id $PID).Path }

    $taskArgs = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $watchTarget + '"'
    try {
        $action = New-ScheduledTaskAction -Execute $psExe -Argument $taskArgs
        $trigger = New-ScheduledTaskTrigger -AtLogOn -User $currentUser
        $principal = New-ScheduledTaskPrincipal -UserId $currentUser -LogonType Interactive -RunLevel Highest
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -StartWhenAvailable -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
        Register-ScheduledTask -TaskName $script:ToolTaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description '极域脱控：检测已批准的 U 盘插入并启动 JiYuTrainer' -Force -ErrorAction Stop | Out-Null
    } catch {
        Exit-WithError ('注册计划任务失败: ' + $_.Exception.Message)
    }

    $taskStarted = $false
    try {
        Start-ScheduledTask -TaskName $script:ToolTaskName -ErrorAction Stop
        $taskStarted = $true
    } catch {
        Write-Host ('警告：计划任务已注册，但立即启动失败: ' + $_.Exception.Message) -ForegroundColor Yellow
    }
    Start-Sleep -Milliseconds 1200

    Write-Host ''
    Write-Host '自动触发已安装。' -ForegroundColor Green
    Write-Host ('计划任务: ' + $script:ToolTaskName)
    Write-Host ('监视器目录: ' + $programDir)
    Write-Host ('绑定的 U 盘相对路径: ' + $exeRel)
    Write-Host ('已批准的程序 SHA-256: ' + $actualHash)
    if ($taskStarted) {
        Write-Host '监视器现已启动。因为 U 盘当前插着，若一切正常，JiYuTrainer 会在约 2 秒内被启动一次。'
    } else {
        Write-Host '请注销并重新登录，或手动重启电脑后再测试。' -ForegroundColor Yellow
    }
    Write-Host ''
    Write-Host '提醒：首次使用请先运行“启动极域脱控.cmd”并接受 JiYuTrainer 自带协议。'
    Write-Host '以后在已登录状态下重新插入该 U 盘即可自动触发，无需再点 UAC。'
    Write-Host '同一台电脑更换 U 盘、移动文件夹或替换 JiYuTrainer.exe 后需重新运行本安装脚本。'
    Wait-Close
    exit 0
} catch {
    Exit-WithError ('安装失败: ' + $_.Exception.Message)
}
