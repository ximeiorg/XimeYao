# 四条构建线：引擎（librime / libxime）× 加速（CPU / CUDA）。
#
# 每条线用**独立 cargo 目标目录**，互不覆盖产物：
#   <base>                CPU  + librime   （与 rebuild.ps1 默认一致）
#   <base>-cuda           CUDA + librime
#   <base>-libxime        CPU  + libxime
#   <base>-cuda-libxime   CUDA + libxime
# 产物汇总到 <base>\matrix\<engine>-<accel>\，文件名带 flavor 后缀，便于并排试。
#
# 用法：
#   .\build-matrix.ps1                          # 四条线全建（CUDA 线需 CUDA 环境）
#   .\build-matrix.ps1 -Engine libxime          # 只建 libxime 两条
#   .\build-matrix.ps1 -Engine librime -Accel cpu
#
# 注意（`D-029`）：
#   - libxime 线用 `--no-default-features --features <pkg>/libxime`，产物**不含** rime.dll；
#   - 两条引擎线的用户数据不互通，试的时候别共用 %APPDATA%\Xime。
#   - CUDA 线要求 CUDA 13 运行库 + SHERPA_ONNX_ARCHIVE_DIR（见 crates/winxime-speech）。

param(
    [ValidateSet('all', 'librime', 'libxime')][string]$Engine = 'all',
    [ValidateSet('all', 'cpu', 'cuda')][string]$Accel = 'all',
    [switch]$SkipTests
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

function Resolve-BaseTarget {
    param([string]$RepoRoot)
    if ($env:CARGO_TARGET_DIR) { return $env:CARGO_TARGET_DIR }
    $configs = @()
    if ($env:CARGO_HOME) { $configs += (Join-Path $env:CARGO_HOME 'config.toml') }
    if ($env:USERPROFILE) { $configs += (Join-Path $env:USERPROFILE '.cargo\config.toml') }
    foreach ($cfg in ($configs | Select-Object -Unique)) {
        if (-not (Test-Path $cfg)) { continue }
        $hit = Select-String -Path $cfg -Pattern '^\s*target-dir\s*=\s*"([^"]+)"' -ErrorAction SilentlyContinue |
            Select-Object -Last 1
        if ($hit) { return ($hit.Matches[0].Groups[1].Value -replace '\\\\', '\') }
    }
    return (Join-Path $RepoRoot 'target')
}

$baseTarget = Resolve-BaseTarget -RepoRoot $root
$dist = Join-Path $baseTarget 'matrix'
$cargoExe = (Get-Command cargo -ErrorAction SilentlyContinue).Source
if (-not $cargoExe) { Write-Host 'ERROR: 找不到 cargo.exe' -ForegroundColor Red; exit 1 }

$engines = if ($Engine -eq 'all') { @('librime', 'libxime') } else { @($Engine) }
$accels = if ($Accel -eq 'all') { @('cpu', 'cuda') } else { @($Accel) }

$built = @()
$failed = @()

foreach ($engine in $engines) {
    foreach ($accel in $accels) {
        $suffix = ''
        if ($accel -eq 'cuda') { $suffix += '-cuda' }
        if ($engine -eq 'libxime') { $suffix += '-libxime' }
        $targetDir = "$baseTarget$suffix"
        $cell = "$engine-$accel"

        Write-Host ""
        Write-Host "=== [$cell] target=$targetDir ===" -ForegroundColor Cyan
        $env:CARGO_TARGET_DIR = $targetDir

        $cargoArgs = @('build', '--release')
        $featureList = @()
        if ($engine -eq 'libxime') {
            $cargoArgs += '--no-default-features'
            $featureList += 'winxime-server/libxime', 'winxime-tsf/libxime', 'winxime-setup/libxime'
        }
        if ($accel -eq 'cuda') { $featureList += 'winxime-server/speech-cuda' }
        if ($featureList.Count -gt 0) { $cargoArgs += @('--features', ($featureList -join ',')) }

        & $cargoExe @cargoArgs
        if ($LASTEXITCODE -ne 0) {
            Write-Host "[$cell] 构建失败（exit=$LASTEXITCODE）" -ForegroundColor Red
            $failed += $cell
            continue
        }

        $release = Join-Path $targetDir 'release'
        $out = Join-Path $dist $cell
        New-Item -ItemType Directory -Force -Path $out | Out-Null
        foreach ($exe in @('winxime-server.exe', 'winxime_tsf.dll', 'winxime-setup.exe', 'winxime-tsf-register.exe')) {
            $src = Join-Path $release $exe
            if (Test-Path $src) { Copy-Item $src (Join-Path $out $exe) -Force }
        }
        # libxime 线不该有 C++ 引擎运行库；出现了就说明 feature 穿透漏了（`D-029`）。
        $rimeDll = Join-Path $release 'rime.dll'
        if ($engine -eq 'librime' -and (Test-Path $rimeDll)) {
            Copy-Item $rimeDll (Join-Path $out 'rime.dll') -Force
        } elseif ($engine -eq 'libxime' -and (Test-Path $rimeDll)) {
            Write-Host "[$cell] WARNING: libxime 线仍产出 rime.dll，feature 穿透有问题" -ForegroundColor Yellow
        }
        Write-Host "[$cell] -> $out" -ForegroundColor Green
        $built += $cell
    }
}

Write-Host ""
Write-Host "完成：$($built -join ', ')" -ForegroundColor Green
if ($failed.Count -gt 0) {
    Write-Host "失败：$($failed -join ', ')" -ForegroundColor Red
    exit 1
}
