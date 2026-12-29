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
function Request-Restart {
    Write-Host '請先儲存文件。受保護且未排除的變更可能在重開後消失。'
    if ((Read-Host '立即重新開機？輸入 Y 重開，直接按 Enter 稍後自行重開') -eq 'Y') {
        & "$sys\shutdown.exe" /r /t 0
        if ($LASTEXITCODE -ne 0) { throw "重新開機失敗，請手動重開。代碼 $LASTEXITCODE" }
    }
}
try {
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw '請按右鍵，以系統管理員身分執行。' }
    if ($env:SystemDrive -ne 'C:') { throw '本工具僅適用 Windows 安裝於 C 槽的電腦。' }
    Write-Host 'UWF 01  啟用 Windows 功能'
    if (!(Confirm-Action '安裝 Windows 統一寫入篩選器功能？')) { return }
    & "$sys\dism.exe" /Online /Enable-Feature /FeatureName:Client-UnifiedWriteFilter /All /NoRestart
    $code = $LASTEXITCODE
    if ($code -notin 0,3010) { throw "DISM 失敗，代碼 $code。請確認 Windows 版本及 DISM 記錄。" }
    Write-Host "DISM 已接受安裝要求，代碼 $code。請重開後執行 02。"
    Request-Restart
} catch {
    Write-Host "[錯誤] $_" -ForegroundColor Red
    Write-Host '已停止。先前的變更不會自動復原，請核對設定再繼續。'
    exit 1
}
