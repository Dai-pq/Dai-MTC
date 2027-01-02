<#
.SYNOPSIS
  Script 1 lệnh smoke-test tự động bản Release APK của OpenNovelAI trên điện thoại Android thật.
.DESCRIPTION
  - Chỉ thao tác duy nhất package `com.opennovelai.open_novel_ai` (tuyệt đối không đụng app khác).
  - Chỉ cài đè bằng `adb install -r` (KHÔNG `pm clear`, KHÔNG gỡ app, KHÔNG chụp màn hình có API Key).
  - Mọi lệnh ADB đều đặt giới hạn thời gian rõ ràng để không bao giờ treo.
.EXAMPLE
  .\tools\adb_smoke.ps1 -ApkPath .\build_artifacts\android\OpenNovelAI-android-arm64-v8a.apk
.EXAMPLE
  .\tools\adb_smoke.ps1 -RunId 53303994709
#>
[CmdletBinding()]
param(
    [string]$ApkPath = "",
    [string]$RunId = "",
    [string]$AdbPath = "C:\Users\Dai\AppData\Local\Android\Sdk\platform-tools\adb.exe",
    [string]$PackageName = "com.opennovelai.open_novel_ai",
    [int]$InstallTimeoutSec = 60
)

$ErrorActionPreference = "Stop"

function Invoke-WithTimeout {
    param(
        [string]$FilePath,
        [string[]]$ArgumentList,
        [int]$TimeoutSec = 30
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = ($ArgumentList | ForEach-Object {
        if ($_ -match '\s') { '"' + $_ + '"' } else { $_ }
    }) -join ' '
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()

    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
    $stderrTask = $proc.StandardError.ReadToEndAsync()

    if (-not $proc.WaitForExit($TimeoutSec * 1000)) {
        try { $proc.Kill() } catch {}
        throw "Timeout sau ${TimeoutSec}s: $FilePath $($psi.Arguments)"
    }
    return [pscustomobject]@{
        ExitCode = $proc.ExitCode
        StdOut   = $stdoutTask.Result
        StdErr   = $stderrTask.Result
    }
}

if (-not (Test-Path $AdbPath)) {
    throw "Không tìm thấy adb.exe tại: $AdbPath"
}

Write-Host "=== 1. Kiểm tra thiết bị Android (timeout 10s) ===" -ForegroundColor Cyan
$devRes = Invoke-WithTimeout -FilePath $AdbPath -ArgumentList @("devices", "-l") -TimeoutSec 10
Write-Host $devRes.StdOut
$deviceLines = ($devRes.StdOut -split "`r?`n") | Where-Object { $_ -match "\s+device(\s|$)" }
if (-not $deviceLines) {
    Write-Warning "[CHƯA ĐO - thiết bị chưa kết nối] Không tìm thấy thiết bị ở trạng thái 'device'."
    exit 2
}

if ([string]::IsNullOrWhiteSpace($ApkPath) -and -not [string]::IsNullOrWhiteSpace($RunId)) {
    $dlDir = Join-Path $PSScriptRoot "..\build_artifacts\android\run_$RunId"
    New-Item -ItemType Directory -Force -Path $dlDir | Out-Null
    Write-Host "=== 1b. Tải artifact open-novel-ai-android-arm64 từ CI run $RunId ===" -ForegroundColor Cyan
    $ghCmd = "C:\Users\Dai\.gemini\config\plugins\github\skills\github\scripts\gh.cmd"
    if (-not (Test-Path $ghCmd)) { $ghCmd = "gh" }
    & $ghCmd run download $RunId -n open-novel-ai-android-arm64 -D $dlDir
    $ApkPath = Join-Path $dlDir "OpenNovelAI-android-arm64-v8a.apk"
}

if (-not [string]::IsNullOrWhiteSpace($ApkPath)) {
    if (-not (Test-Path $ApkPath)) {
        throw "Không tìm thấy tệp APK: $ApkPath"
    }
    $sizeMb = [Math]::Round((Get-Item $ApkPath).Length / 1MB, 2)
    Write-Host "=== 2. Cài đè APK ($sizeMb MB, timeout ${InstallTimeoutSec}s) ===" -ForegroundColor Cyan
    $inst = Invoke-WithTimeout -FilePath $AdbPath -ArgumentList @("install", "-r", $ApkPath) -TimeoutSec $InstallTimeoutSec
    Write-Host $inst.StdOut
    if ($inst.ExitCode -ne 0) {
        Write-Error "Cài đặt thất bại: $($inst.StdErr)"
        exit 1
    }
} else {
    Write-Host "=== 2. Bỏ qua bước cài APK (không truyền -ApkPath hoặc -RunId) ===" -ForegroundColor Yellow
}

Write-Host "=== 3. Xóa bộ đệm logcat & Khởi động lạnh đo am start -W ===" -ForegroundColor Cyan
[void](Invoke-WithTimeout -FilePath $AdbPath -ArgumentList @("shell", "am", "force-stop", $PackageName) -TimeoutSec 10)
[void](Invoke-WithTimeout -FilePath $AdbPath -ArgumentList @("logcat", "-c") -TimeoutSec 10)
$startRes = Invoke-WithTimeout -FilePath $AdbPath -ArgumentList @("shell", "am", "start", "-W", "-n", "$PackageName/.MainActivity") -TimeoutSec 20
Write-Host $startRes.StdOut

Start-Sleep -Seconds 3

Write-Host "=== 4. Thu thập RAM (dumpsys meminfo) ===" -ForegroundColor Cyan
$memRes = Invoke-WithTimeout -FilePath $AdbPath -ArgumentList @("shell", "dumpsys", "meminfo", $PackageName) -TimeoutSec 15
($memRes.StdOut -split "`r?`n") | Where-Object { $_ -match "TOTAL PSS|TOTAL RSS|Native Heap|Dalvik Heap|Graphics" } | ForEach-Object { Write-Host $_ }

Write-Host "=== 5. Trạng thái sạc & WakeLock (dumpsys battery / batterystats) ===" -ForegroundColor Cyan
$batRes = Invoke-WithTimeout -FilePath $AdbPath -ArgumentList @("shell", "dumpsys", "battery") -TimeoutSec 10
($batRes.StdOut -split "`r?`n") | Where-Object { $_ -match "USB powered|AC powered|level:" } | ForEach-Object { Write-Host $_ }
$bsRes = Invoke-WithTimeout -FilePath $AdbPath -ArgumentList @("shell", "dumpsys", "batterystats", $PackageName) -TimeoutSec 15
($bsRes.StdOut -split "`r?`n") | Where-Object { $_ -match "Wake lock|Foreground service|wakelock_plus" } | Select-Object -First 15 | ForEach-Object { Write-Host $_ }

Write-Host "=== 6. Kiểm tra logcat lỗi nghiêm trọng (FATAL / SQLiteException / ANR) ===" -ForegroundColor Cyan
$logRes = Invoke-WithTimeout -FilePath $AdbPath -ArgumentList @("logcat", "-d", "-v", "time") -TimeoutSec 15
$badLines = ($logRes.StdOut -split "`r?`n") | Where-Object {
    $_ -match $PackageName -and $_ -match "FATAL EXCEPTION|SQLiteException|ANR in|Unhandled Exception"
}
if ($badLines) {
    Write-Warning "Phát hiện lỗi trong logcat:"
    $badLines | Select-Object -First 20 | ForEach-Object { Write-Host $_ -ForegroundColor Red }
    exit 1
} else {
    Write-Host "0 lỗi FATAL / SQLiteException / ANR trong logcat cho $PackageName." -ForegroundColor Green
}
