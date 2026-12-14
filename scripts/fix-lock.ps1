# 修复 Cargo.lock：把 8 个 core 依赖的 git `source` 行找回来。
#
# 为什么需要这一步：
#   本仓 `.cargo/config.toml` 里的 `[patch]` 把 libimedesktop 的 8 个 crate 换成本地克隆
#   （因为 cargo 的 git 检出**不包含 librime 子模块**，没有本地克隆就编不了 librime）。
#   只要带着这个 patch 跑任何 cargo 命令，cargo 就会把锁文件里这 8 条
#   `source = "git+https://…libimedesktop.git?rev=…"` **整行删掉**，改记成 path 依赖——
#   本地能编，但这样的锁文件推到 CI 上会让"以 git source 为准"的构建失败。
#
#   所以：跑完 rebuild.ps1 / cargo build 之后，执行本脚本把锁文件复原。
#
# 用法（PowerShell）：
#   powershell -ExecutionPolicy Bypass -File .\scripts\fix-lock.ps1
#   powershell -ExecutionPolicy Bypass -File .\scripts\fix-lock.ps1 -Check   # 只检查，不改

param(
    [switch]$Check
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$configRel = ".cargo\config.toml"
$configPath = Join-Path $repoRoot $configRel
$lockPath = Join-Path $repoRoot "Cargo.lock"

if (-not (Test-Path $lockPath)) { Write-Host "ERROR: 找不到 Cargo.lock" -ForegroundColor Red; exit 1 }

function Get-GitSourceCount {
    param([string]$Path)
    (Select-String -Path $Path -Pattern 'source = "git\+.*libimedesktop\.git' -ErrorAction SilentlyContinue | Measure-Object).Count
}

$before = Get-GitSourceCount -Path $lockPath
Write-Host "当前锁文件里的 libimedesktop git source 条数: $before" -ForegroundColor Gray
if ($before -ge 8) {
    Write-Host "锁文件已经是 git source 形态，无需修复。" -ForegroundColor Green
    exit 0
}
if ($Check) {
    Write-Host "锁文件缺 git source（应 ≥8 条）——提交前请跑一次本脚本。" -ForegroundColor Yellow
    exit 1
}

# 移开 [patch]（否则 cargo 又把 source 抹掉），刷新锁文件，再把 patch 放回去。
$parked = "$configPath.parked"
if (Test-Path $configPath) { Move-Item $configPath $parked -Force }
try {
    Push-Location $repoRoot
    # cargo 往 stderr 打进度（"Updating git repository …"），在 $ErrorActionPreference=Stop 下
    # 会被 PowerShell 5.1 当成 NativeCommandError 抛出来，所以这一段临时放宽。
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & cargo fetch 2>&1 | Out-Null
    $fetchExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    Pop-Location
    if ($fetchExit -ne 0) {
        Write-Host "ERROR: cargo fetch 失败（exit=$fetchExit），锁文件可能没更新。" -ForegroundColor Red
        exit 1
    }
} finally {
    if (Test-Path $parked) { Move-Item $parked $configPath -Force }
}

$after = Get-GitSourceCount -Path $lockPath
Write-Host "修复后: $after 条" -ForegroundColor Gray
if ($after -lt 8) {
    Write-Host "ERROR: 仍缺 git source，请手工检查 Cargo.toml 的 rev 与网络。" -ForegroundColor Red
    exit 1
}
Write-Host "完成。注意：之后**不要再带着 [patch] 跑 cargo**，否则又会被抹掉。" -ForegroundColor Green
