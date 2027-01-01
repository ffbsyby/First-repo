# 极域脱控 - 卸载自动触发组件
# 只清理本工具注册的计划任务与 C:\ProgramData\JiYuTuokong，不删除 U 盘文件。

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
        Exit-WithError '未获得管理员权限或已取消 UAC。'
    }
}

try {
    Write-Host '停止监视器并注销计划任务...'
    Stop-ToolWatcher

    $unregisterError = $null
    try {
        Unregister-ScheduledTask -TaskName $script:ToolTaskName -Confirm:$false -ErrorAction Stop
    } catch {
        $unregisterError = $_.Exception.Message
    }

    $taskStillExists = $false
    try {
        $taskStillExists = [bool](Get-ScheduledTask -TaskName $script:ToolTaskName -ErrorAction SilentlyContinue)
    } catch {
        $taskStillExists = $false
    }
    if ($taskStillExists) {
        Exit-WithError ('无法删除计划任务 ' + $script:ToolTaskName + '（可能有策略限制）。' + $(if ($unregisterError) { ' ' + $unregisterError } else { '' }))
    }

    # 再清理一次可能刚被任务拉起的进程
    foreach ($procId in @(Get-ToolWatcherProcessIds)) {
        try { Stop-Process -Id $procId -Force -ErrorAction Stop } catch { }
    }
    Start-Sleep -Milliseconds 300

    $programDir = $script:ToolProgramDir
    if ([System.IO.Directory]::Exists($programDir)) {
        for ($i = 0; $i -lt 5 -and [System.IO.Directory]::Exists($programDir); $i++) {
            try {
                Remove-Item -LiteralPath $programDir -Recurse -Force -ErrorAction Stop
            } catch {
                Start-Sleep -Milliseconds 500
            }
        }
    }
    if ([System.IO.Directory]::Exists($programDir)) {
        Exit-WithError ('无法完全删除目录 ' + $programDir + '，请重启后重试或手动删除。')
    }

    Write-Host ''
    Write-Host '自动触发组件已卸载。' -ForegroundColor Green
    Write-Host ('已注销计划任务: ' + $script:ToolTaskName)
    Write-Host ('已删除目录: ' + $programDir)
    Write-Host 'U 盘上的文件未被改动。JiYuTrainer 自身产生的临时文件/驱动请在 JiYuTrainer 中处理或重启电脑。'
    Wait-Close
    exit 0
} catch {
    Exit-WithError ('卸载失败: ' + $_.Exception.Message)
}
