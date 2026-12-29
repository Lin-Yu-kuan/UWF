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
    Write-Host 'UWF 05  狀態與暫存'
    if (!(Test-Path -LiteralPath "$sys\uwfmgr.exe")) { throw '找不到 uwfmgr.exe，請確認版本支援 UWF，執行 01 後重新開機。' }
    Invoke-Uwf get-config
    $s = Read-State
    Write-Warning '外借前請核對持續性暫存為關閉，並確認例外清單符合需求。'
    if ($s.On) {
        Write-Host '暫存已使用量'
        Invoke-Uwf overlay get-consumption
        Write-Host '暫存剩餘空間'
        Invoke-Uwf overlay get-availablespace
    } else { Write-Host '目前篩選器關閉，略過即時暫存用量。' }
} catch {
    Write-Host "[錯誤] $_" -ForegroundColor Red
    Write-Host '已停止。先前的變更不會自動復原，請核對設定再繼續。'
    exit 1
}
