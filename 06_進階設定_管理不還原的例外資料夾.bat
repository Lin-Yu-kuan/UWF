@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "UWF_SELF=%~f0"
set "PSDIR=%SystemRoot%\System32"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PSDIR=%SystemRoot%\Sysnative"
"%PSDIR%\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -Command "try { $body=[IO.File]::ReadAllText($env:UWF_SELF).Split(@('#==UWF'+'==#'),2,[StringSplitOptions]::None)[1]; & ([scriptblock]::Create($body)) } catch { Write-Host $_; exit 1 }"
set "rc=%errorlevel%"
if not "%rc%"=="2" if not "%rc%"=="0" echo [ERROR] Operation failed or incomplete. Code %rc%.
pause
exit /b %rc%
#==UWF==#
$ErrorActionPreference = 'Stop'
# Check the installed edition before prompts, elevation checks or UWF calls.
try {
    $win = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
    $edition = [string]$win.EditionID
    $build = [int]$win.CurrentBuild
    if ([string]::IsNullOrWhiteSpace($edition) -or !$build -or !$win.InstallationType -or !$win.CurrentMajorVersionNumber) {
        throw 'Windows 版本資料不完整。'
    }
    $allowed = @('Enterprise','EnterpriseN','EnterpriseS','EnterpriseSN','EnterpriseEval','EnterpriseNEval',
                 'EnterpriseSEval','EnterpriseSNEval','Education','EducationN','IoTEnterprise','IoTEnterpriseS')
    if ($win.InstallationType -ne 'Client' -or $win.CurrentMajorVersionNumber -ne 10 -or
        $build -lt 10240 -or $edition -notin $allowed) {
        Write-Host "[停止] 此工具不支援目前的 Windows 版本（$edition，組建 $build）。" -ForegroundColor Yellow
        Write-Host '僅適用 Windows 10／11 企業版、教育版或 IoT 企業版。家用版與專業版不適用。'
        Write-Host '未執行任何 UWF 操作，未變更系統設定。'
        exit 2
    }
} catch {
    Write-Host "[停止] 無法確認 Windows 版本，未執行任何操作。$_" -ForegroundColor Yellow
    exit 2
}

$sys = [Environment]::SystemDirectory
function Confirm-Action($message) {
    return ((Read-Host "$message [輸入 YES 確認，其他取消]") -eq 'YES')
}
function Invoke-Uwf {
    & "$sys\uwfmgr.exe" @args
    if ($LASTEXITCODE -ne 0) { throw "uwfmgr $args 失敗，代碼 $LASTEXITCODE" }
}
function Get-UwfData($name) {
    Get-CimInstance -Namespace 'root\standardcimv2\embedded' -ClassName "UWF_$name"
}
function Read-State {
    $filter = Get-UwfData Filter
    $volumes = @(Get-UwfData Volume)
    $c = @($volumes | Where-Object { $_.DriveLetter -match '^C:?$' })
    $now = @($c | Where-Object { $_.CurrentSession -eq $true })
    $next = @($c | Where-Object { $_.CurrentSession -eq $false })
    if ($null -eq $filter.CurrentEnabled -or $null -eq $filter.NextEnabled -or
        $now.Count -ne 1 -or $next.Count -ne 1 -or $null -eq $now[0].Protected -or $null -eq $next[0].Protected) {
        throw '無法確認篩選器或 C 槽狀態。請檢查 UWF 安裝與磁碟配置。'
    }
    $other = @($volumes | Where-Object { $_.DriveLetter -notmatch '^C:?$' -and $_.Protected })
    if ($other.Count) { Write-Warning '另有磁碟區設定保護。篩選器開關會影響所有受保護磁碟區。' }
    Write-Host "目前　　篩選器=$($filter.CurrentEnabled)　C 槽設定保護=$($now[0].Protected)"
    Write-Host "下次開機 篩選器=$($filter.NextEnabled)　C 槽設定保護=$($next[0].Protected)"
    Write-Host '兩項都為 True 時，該次工作階段的 C 槽才受保護。'
    return @{On=$filter.CurrentEnabled; Future=$filter.NextEnabled; C=$now[0].Protected; Target=$next[0].Protected; Other=$other.Count}
}
try {
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw '請按右鍵，以系統管理員身分執行。' }
    if ($env:SystemDrive -ne 'C:') { throw '本工具僅適用 Windows 安裝於 C 槽的電腦。' }
    Write-Host 'UWF 06  例外管理'
    if (!(Test-Path -LiteralPath "$sys\uwfmgr.exe")) { throw '找不到 uwfmgr.exe，請確認版本支援 UWF，執行 01 後重新開機。' }
    $s = Read-State
    while ($true) {
        $option = Read-Host '1 查看 C 槽例外　2 新增　3 移除　0 離開'
        if ($option -eq '0' -or $null -eq $option) { return }
        if ($option -eq '1') { Invoke-Uwf file get-exclusions C:; continue }
        if ($option -notin '2','3') { Write-Host '請輸入 0 到 3。'; continue }
        if (!$s.Target) { throw '請先設定 C 槽保護。' }
        $path = Read-Host '輸入 C 槽完整路徑，不加引號，例如 C:\KeepData。按 Enter 取消'
        if ([string]::IsNullOrWhiteSpace($path)) { continue }
        $path = $path.TrimEnd('\')
        if ($path -notmatch '^C:\\[^\\]' -or $path.Substring(3) -match '[:*?"<>|/\x00-\x1f]|[. ](\\|$)|\\\\' -or
            $path -match '\\(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\.|\\|$)') { Write-Warning '請輸入有效的 C 槽絕對路徑，不可為根目錄或含相對路徑。'; continue }
        if ($option -eq '2') {
            if ($path -match '^C:\\(Windows|Program Files( \(x86\))?|ProgramData|System Volume Information|Recovery|Boot)(\\|$)|^C:\\Users(\\[^\\]+)?$' -or
                !(Test-Path -LiteralPath $path)) { Write-Warning '僅可新增已存在且非系統目錄的資料路徑。'; continue }
            $item = $path
            while ($item.Length -gt 3) {
                if ([IO.File]::GetAttributes($item) -band [IO.FileAttributes]::ReparsePoint) { throw '不可使用連結或掛載點。' }
                $item = [IO.Path]::GetDirectoryName($item)
            }
            if (!(Confirm-Action "新增例外 $path ？之後寫入的資料可能永久保留。")) { continue }
            Invoke-Uwf file add-exclusion $path
        } else {
            if (!(Confirm-Action "移除例外 $path ？")) { continue }
            Invoke-Uwf file remove-exclusion $path
        }
        Write-Host '指令已送出。請重新開機後用選項 1 核對清單。'
    }
} catch {
    Write-Host "[錯誤] $_" -ForegroundColor Red
    Write-Host '已停止。先前的變更不會自動復原，請核對設定再繼續。'
    exit 1
}
