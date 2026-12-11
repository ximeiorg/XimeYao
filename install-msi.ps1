# 版本号自动从 Cargo.toml 读取（与 msi-build.ps1 的产物命名一致）
# 产物目录问 cargo（本机全局 target-dir 统一到了共享目录，不写死仓库内 target\）。
$cargoManifest = Join-Path $PSScriptRoot 'Cargo.toml'
# --frozen：只是读目标目录，不该顺手把 Cargo.lock 的 git source 改写成 path（带 [patch] 时会）。
$cargoMeta = & cargo metadata --no-deps --frozen --format-version 1 --manifest-path $cargoManifest 2>$null
if ($LASTEXITCODE -ne 0) {
    # 锁文件与清单不同步时 --frozen 会拒绝；退回普通模式，宁可脏锁也要拿到正确路径。
    $cargoMeta = & cargo metadata --no-deps --format-version 1 --manifest-path $cargoManifest 2>$null
}
$cargoTarget = $null
if ($LASTEXITCODE -eq 0 -and $cargoMeta) {
    try { $cargoTarget = (($cargoMeta -join "`n") | ConvertFrom-Json).target_directory } catch { }
}
if (-not $cargoTarget) { $cargoTarget = Join-Path $PSScriptRoot 'target' }
$wixDir = Join-Path $cargoTarget 'wix'

$version = "0.1.0"
$cargoTomlContent = Get-Content (Join-Path $repoRoot "Cargo.toml") -Raw
if ($cargoTomlContent -match 'version\s*=\s*"([^"]+)"') {
    $version = $matches[1]
}
$msiPath = Join-Path $wixDir "ximeyao-$version-x86_64.msi"

if (-not (Test-Path $msiPath)) {
    Write-Host "MSI not found: $msiPath" -ForegroundColor Red
    Write-Host "Run msi-build.ps1 first" -ForegroundColor Yellow
    exit 1
}

Write-Host "Uninstalling old version..." -ForegroundColor Yellow
Start-Process msiexec -ArgumentList "/x `{C82D0C18-FE61-4F32-BB15-1D87BC5912A2`} /qn /norestart" -Wait -NoNewWindow
Write-Host "Old version uninstalled (or not present)" -ForegroundColor Green

Write-Host "Installing new version..." -ForegroundColor Yellow
Start-Process msiexec -ArgumentList "/i `"$msiPath`" /passive" -Wait -NoNewWindow

Write-Host "Installation complete!" -ForegroundColor Green
Write-Host "Location: C:\Program Files\Xime" -ForegroundColor Cyan