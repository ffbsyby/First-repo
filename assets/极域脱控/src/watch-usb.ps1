# 极域脱控 - U 盘监视器
# 正常运行时由计划任务以当前登录用户的最高权限启动，无窗口常驻。
# 测试参数：-DryRun、-MaxPasses、-SimulateRoot、-ConfigPath、-LogPath、-PollMilliseconds

[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$Once,
    [int]$MaxPasses = 0,
    [string]$SimulateRoot = '',
    [string]$ConfigPath = '',
    [string]$LogPath = '',
    [int]$PollMilliseconds = 0
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib.ps1')

if ($Once -and $MaxPasses -le 0) { $MaxPasses = 1 }
if (-not $ConfigPath) { $ConfigPath = $script:ToolConfigPath }
if (-not $LogPath) { $LogPath = $script:ToolLogPath }

$logEnabled = $true
if ($DryRun -and -not $PSBoundParameters.ContainsKey('LogPath')) { $logEnabled = $false }

function Write-WatchLog {
    param([string]$Message, [string]$Level = 'INFO')
    if ($logEnabled) {
        Write-ToolLog -Message $Message -Level $Level -LogPath $LogPath
    }
}

function Write-DryRun {
    param([string]$Entity, [string]$Path = '')
    if ($DryRun) {
        if ($Path) { Write-Output ('DRY-RUN {0} {1}' -f $Entity, $Path) }
        else { Write-Output ('DRY-RUN {0}' -f $Entity) }
    }
}

$config = $null
try {
    $config = Read-ToolConfig -Path $ConfigPath
} catch {
    $config = $null
}

if ($null -eq $config -or -not (Test-ToolConfig -Config $config)) {
    Write-WatchLog -Message ('配置无效或不存在: ' + $ConfigPath) -Level 'ERROR'
    if ($DryRun) { Write-Output ('DRY-RUN ERROR CONFIG_INVALID ' + $ConfigPath) }
    exit 2
}

if ($PollMilliseconds -le 0) {
    $PollMilliseconds = [int]([int]$config.PollSeconds * 1000)
}
if ($PollMilliseconds -lt 100) { $PollMilliseconds = 100 }

# 真实常驻模式使用互斥量保证单实例；干跑和有限轮次测试不使用。
$mutex = $null
$haveMutex = $false
if (-not $DryRun -and $MaxPasses -eq 0) {
    try {
        $mutex = New-Object System.Threading.Mutex($false, 'Local\JiYuTuokongUSBWatch')
        $haveMutex = $mutex.WaitOne(0)
    } catch {
        $haveMutex = $false
    }
    if (-not $haveMutex) {
        Write-WatchLog -Message '已有另一个监视器实例在运行，本实例退出。'
        if ($mutex) { try { $mutex.Dispose() } catch { } }
        exit 0
    }
}

$launched = @{}
$pass = 0

try {
    while ($true) {
        $pass++

        $candidates = @()
        try {
            $candidates = @(Get-ToolLaunchCandidates -Config $config -SimulateRoot $SimulateRoot)
        } catch {
            Write-WatchLog -Message ('枚举驱动器失败: ' + $_.Exception.Message) -Level 'ERROR'
        }

        $present = @{}
        foreach ($c in $candidates) {
            $present[$c.Root] = $true

            if ($c.Status -eq 'marker-missing') {
                Write-DryRun -Entity 'NO_MATCH' -Path $c.Root
                continue
            }
            if ($c.Status -eq 'exe-missing') {
                Write-WatchLog -Message ('标记存在但程序缺失: ' + [string]$c.ExePath) -Level 'WARN'
                Write-DryRun -Entity 'SKIP EXE_MISSING' -Path ([string]$c.ExePath)
                continue
            }
            if ($c.Status -eq 'marker-invalid') {
                Write-WatchLog -Message ('标记文件格式无效: ' + [string]$c.MarkerPath) -Level 'WARN'
                Write-DryRun -Entity 'SKIP MARKER_INVALID' -Path ([string]$c.MarkerPath)
                continue
            }
            if ($c.Status -ne 'ok') {
                Write-WatchLog -Message ('检查启动条件出错: ' + [string]$c.Detail) -Level 'ERROR'
                Write-DryRun -Entity 'ERROR CANDIDATE' -Path ([string]$c.Root)
                continue
            }

            if ($launched.ContainsKey($c.Root)) {
                Write-DryRun -Entity 'SKIP ALREADY_LAUNCHED' -Path ([string]$c.ExePath)
                continue
            }

            $actual = $null
            try {
                $actual = Get-ToolSha256 -Path ([string]$c.ExePath)
            } catch {
                Write-WatchLog -Message ('计算哈希失败: ' + $_.Exception.Message) -Level 'ERROR'
                continue
            }

            if (-not $actual -or ($actual -ine [string]$config.ApprovedSha256)) {
                Write-WatchLog -Message ('哈希不匹配，拒绝启动: ' + [string]$c.ExePath) -Level 'WARN'
                Write-DryRun -Entity 'SKIP HASH_MISMATCH' -Path ([string]$c.ExePath)
                continue
            }

            if ($DryRun) {
                $launched[$c.Root] = $true
                Write-DryRun -Entity 'WOULD_LAUNCH' -Path ([string]$c.ExePath)
                Write-WatchLog -Message ('干跑：将启动 ' + [string]$c.ExePath)
                continue
            }

            try {
                $running = @(Get-Process -Name 'JiYuTrainer' -ErrorAction SilentlyContinue)
                if ($running.Count -gt 0) {
                    $launched[$c.Root] = $true
                    Write-WatchLog -Message ('已存在 JiYuTrainer 进程，跳过重复启动: ' + [string]$c.ExePath)
                    continue
                }

                Start-Process -FilePath ([string]$c.ExePath) -ArgumentList '-hidden' -WorkingDirectory (Split-Path -Parent ([string]$c.ExePath)) -ErrorAction Stop | Out-Null
                $launched[$c.Root] = $true
                Write-WatchLog -Message ('已启动 JiYuTrainer: ' + [string]$c.ExePath)
            } catch {
                Write-WatchLog -Message ('启动 JiYuTrainer 失败: ' + $_.Exception.Message) -Level 'ERROR'
            }
        }

        if ($DryRun -and $candidates.Count -eq 0) {
            Write-DryRun -Entity 'NO_MATCH'
        }

        # 驱动器消失后解除去重，重新插入可再次触发。
        foreach ($key in @($launched.Keys)) {
            if (-not $present.ContainsKey($key)) {
                $launched.Remove($key)
            }
        }

        if ($MaxPasses -gt 0 -and $pass -ge $MaxPasses) { break }

        Start-Sleep -Milliseconds $PollMilliseconds
    }
} finally {
    if ($mutex) {
        if ($haveMutex) {
            try { $mutex.ReleaseMutex() } catch { }
        }
        try { $mutex.Dispose() } catch { }
    }
}

exit 0
