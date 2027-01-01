# 极域脱控 - 共用函数（兼容 Windows PowerShell 5.1）
# 本文件会被复制到 C:\ProgramData\JiYuTuokong，请勿在其中写死 U 盘盘符。

$script:ToolProductName      = '极域脱控'
$script:ToolTaskName         = 'JiYuTuokong-USBWatch'
$script:ToolProgramDir       = Join-Path $env:ProgramData 'JiYuTuokong'
$script:ToolConfigPath       = Join-Path $script:ToolProgramDir 'config.json'
$script:ToolLogPath          = Join-Path $script:ToolProgramDir 'watch.log'
$script:ToolMarkerFileName   = '.jyt-tuokong'
$script:ToolMarkerFormat     = 'format=1'
$script:ToolMaxLogBytes      = 524288
$script:ToolJiYuVersion      = '1.7.6'

function Test-ToolIsAdmin {
    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object System.Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-ToolElevateSelf {
    param([string[]]$ExtraArguments = @())
    $hostExe = (Get-Process -Id $PID).Path
    $argString = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '"'
    foreach ($a in $ExtraArguments) {
        $argString += ' ' + $a
    }
    Start-Process -FilePath $hostExe -ArgumentList $argString -Verb RunAs | Out-Null
}

function Get-ToolSha256 {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not [System.IO.File]::Exists($Path)) { return $null }
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Write-ToolLog {
    param(
        [Parameter(Mandatory = $true)][string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR')][string]$Level = 'INFO',
        [string]$LogPath = $script:ToolLogPath
    )
    try {
        $dir = Split-Path -Parent $LogPath
        if ($dir -and -not [System.IO.Directory]::Exists($dir)) {
            [void][System.IO.Directory]::CreateDirectory($dir)
        }
        if ([System.IO.File]::Exists($LogPath)) {
            $len = (Get-Item -LiteralPath $LogPath).Length
            if ($len -gt $script:ToolMaxLogBytes) {
                $backup = $LogPath + '.1'
                if ([System.IO.File]::Exists($backup)) {
                    Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
                }
                Move-Item -LiteralPath $LogPath -Destination $backup -Force -ErrorAction SilentlyContinue
            }
        }
        $line = '[{0}] [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
        Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
    } catch {
        # 日志失败不能影响主流程
    }
}

function Read-ToolConfig {
    param([string]$Path = $script:ToolConfigPath)
    if (-not [System.IO.File]::Exists($Path)) { return $null }
    $json = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($json)) { return $null }
    return ($json | ConvertFrom-Json)
}

function Test-ToolConfig {
    param($Config)
    if ($null -eq $Config) { return $false }
    if ($Config.Version -ne 1) { return $false }
    foreach ($name in @('MarkerRelativePath', 'ExeRelativePath', 'ApprovedSha256', 'PollSeconds')) {
        if ($null -eq $Config.$name -or [string]::IsNullOrWhiteSpace([string]$Config.$name)) { return $false }
    }
    foreach ($p in @([string]$Config.MarkerRelativePath, [string]$Config.ExeRelativePath)) {
        if ([System.IO.Path]::IsPathRooted($p)) { return $false }
        if ($p -match '(^|\\)\.\.(\\|$)') { return $false }
    }
    if ([string]$Config.ApprovedSha256 -notmatch '^[0-9A-Fa-f]{64}$') { return $false }
    try {
        $poll = [int]$Config.PollSeconds
        if ($poll -lt 1) { return $false }
    } catch {
        return $false
    }
    return $true
}

function Get-ToolLaunchCandidates {
    param(
        [Parameter(Mandatory = $true)]$Config,
        [string]$SimulateRoot = ''
    )

    $roots = New-Object 'System.Collections.Generic.List[string]'

    if ($SimulateRoot) {
        if ([System.IO.Directory]::Exists($SimulateRoot)) {
            $simRoot = [System.IO.Path]::GetFullPath($SimulateRoot)
            # 驱动器根必须保留尾随反斜杠，否则 Path.Combine 会生成盘符相对路径。
            if ($simRoot -notmatch '^[A-Za-z]:\\$') { $simRoot = $simRoot.TrimEnd('\') }
            $roots.Add($simRoot)
        }
    } else {
        $systemRoot = [System.IO.Path]::GetPathRoot($env:SystemRoot).TrimEnd('\')
        foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
            try {
                if (-not $d.IsReady) { continue }
                if ($d.DriveType -ne [System.IO.DriveType]::Removable -and $d.DriveType -ne [System.IO.DriveType]::Fixed) { continue }
                $r = $d.RootDirectory.FullName
                if ($r.TrimEnd('\') -ieq $systemRoot) { continue }
                $roots.Add($r)
            } catch {
                continue
            }
        }
    }

    $results = @()
    foreach ($root in $roots) {
        $markerPath = $null
        $exePath = $null
        $status = 'ok'
        $detail = ''
        try {
            $markerPath = [System.IO.Path]::Combine($root, [string]$Config.MarkerRelativePath)
            $exePath = [System.IO.Path]::Combine($root, [string]$Config.ExeRelativePath)

            if (-not [System.IO.File]::Exists($markerPath)) {
                $status = 'marker-missing'
            } elseif (-not [System.IO.File]::Exists($exePath)) {
                $status = 'exe-missing'
            } else {
                $markerText = ([System.IO.File]::ReadAllText($markerPath)).Trim()
                if ($markerText -ne $script:ToolMarkerFormat) {
                    $status = 'marker-invalid'
                }
            }
        } catch {
            $status = 'error'
            $detail = $_.Exception.Message
        }

        $results += [pscustomobject]@{
            Root       = $root
            MarkerPath = $markerPath
            ExePath    = $exePath
            Status     = $status
            Detail     = $detail
        }
    }
    return $results
}

function Get-ToolWatcherProcessIds {
    $needle = [System.IO.Path]::Combine($script:ToolProgramDir, 'watch-usb.ps1')
    $ids = @()
    try {
        $procs = Get-CimInstance -ClassName Win32_Process -Filter "Name='powershell.exe' OR Name='pwsh.exe'" -ErrorAction Stop
        foreach ($p in $procs) {
            if ($p.CommandLine -and $p.CommandLine.IndexOf($needle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $ids += [int]$p.ProcessId
            }
        }
    } catch {
        # 查询失败时返回空集合；后续仍有计划任务层面的停止
    }
    return $ids
}

function Stop-ToolWatcher {
    try {
        Stop-ScheduledTask -TaskName $script:ToolTaskName -ErrorAction Stop
    } catch {
        # 任务不存在或未运行时忽略
    }
    foreach ($procId in @(Get-ToolWatcherProcessIds)) {
        try {
            Stop-Process -Id $procId -Force -ErrorAction Stop
        } catch {
        }
    }
    Start-Sleep -Milliseconds 600
}
