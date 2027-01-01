# 极域脱控 - 手动启动入口（不安装自动触发时使用）
# 以管理员权限启动 JiYuTrainer 的可见界面，便于查看状态与配置功能。

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

try {
    if (-not (Test-ToolIsAdmin)) {
        Write-Host '正在请求管理员权限...'
        try {
            Invoke-ToolElevateSelf
            exit 0
        } catch {
            Write-Host '未获得管理员权限（UAC 被取消）。' -ForegroundColor Red
            exit 1
        }
    }

    $exePath = Join-Path (Split-Path -Parent $PSScriptRoot) 'bin\JiYuTrainer.exe'
    if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
        Write-Host '未找到 bin\JiYuTrainer.exe，工具文件不完整。' -ForegroundColor Red
        exit 1
    }

    Start-Process -FilePath $exePath -WorkingDirectory (Split-Path -Parent $exePath) -ErrorAction Stop | Out-Null
    Write-Host '已启动 JiYuTrainer。'
    exit 0
} catch {
    Write-Host ('启动失败: ' + $_.Exception.Message) -ForegroundColor Red
    exit 1
}
