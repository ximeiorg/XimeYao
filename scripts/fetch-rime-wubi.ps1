# 下载 rime-wubi 方案文件到仓库根目录的 `rime-wubi\`。
#
# 为什么不再用 submodule：
#   方案文件是**打包内容**，不是源码。submodule 会把"能不能构建出安装包"绑在
#   每个克隆者/CI 是否正确执行 `--recursive` 上（忘加就是空目录，打包出来缺方案），
#   而且它多一层 `.git/modules` 状态，清理/打包脚本还得小心别把 `.git` 拷进用户数据。
#   改成：**按固定提交下载 zip、解到 `rime-wubi\`、打上提交标记**。目录进 .gitignore，
#   打包脚本与 CI 用的是同一套下载逻辑，产物可复现（提交号写死在下面）。
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File .\scripts\fetch-rime-wubi.ps1
#   powershell -ExecutionPolicy Bypass -File .\scripts\fetch-rime-wubi.ps1 -Force   # 强制重下
#
# 约定：
#   - 目标目录：<仓库根>\rime-wubi（msix-bundle.ps1 / msi-build.ps1 / CI 都读这个路径）
#   - 缓存标记：rime-wubi\.fetched-commit，内容为本脚本 PINNED_COMMIT；命中就跳过下载
#   - 下载源：GitHub codeload 的 zip（不需要 git 客户端，CI 与本地一致）

param(
    [string]$RepoRoot = (Split-Path -Parent $PSScriptRoot),
    [switch]$Force
)

$ErrorActionPreference = "Stop"

# 固定的 rime-wubi 提交（原 submodule 指向的 2.1.2-8-ga9d394b）。
# 升级方案文件时改这里，并在 PR 里说明改到了哪个 tag/提交。
$PinnedCommit = "a9d394b6abf1c9223c22830f3e5c6b61b57740c1"
$RepoSlug = "kingzcheung/rime-wubi"

$dest = Join-Path $RepoRoot "rime-wubi"
$marker = Join-Path $dest ".fetched-commit"

# 两级缓存，保证「不是每次构建都下」：
#   1) 仓库里的 rime-wubi\ + .fetched-commit —— 命中直接返回，零网络；
#   2) 用户级 zip 缓存 %LOCALAPPDATA%\Xime\cache\rime-wubi-<sha>.zip —— 目录被删（
#      git clean -xfd、换分支等）时不必重下，直接从本地 zip 解。
#      CI 上是空的，所以 CI 另配 actions/cache 缓存 rime-wubi 目录（见 ci.yml）。
# 想彻底重下：-Force。
$cacheDir = if ($env:RIME_WUBI_CACHE) { $env:RIME_WUBI_CACHE } else { Join-Path $env:LOCALAPPDATA "Xime\cache" }
$cacheZip = Join-Path $cacheDir "rime-wubi-$PinnedCommit.zip"

if (-not $Force -and (Test-Path $marker)) {
    $current = (Get-Content -LiteralPath $marker -Raw -ErrorAction SilentlyContinue)
    if ($current -and $current.Trim() -eq $PinnedCommit) {
        Write-Host "rime-wubi 已是 $($PinnedCommit.Substring(0,7))，跳过下载（-Force 可强制重下）" -ForegroundColor DarkGray
        return
    }
}

$url = "https://codeload.github.com/$RepoSlug/zip/$PinnedCommit"
$work = Join-Path ([System.IO.Path]::GetTempPath()) "rime-wubi-$($PinnedCommit.Substring(0,12))"
$zip = "$work.zip"

if (Test-Path $work) { Remove-Item $work -Recurse -Force }
if (Test-Path $zip) { Remove-Item $zip -Force }

# 本地 zip 缓存命中：直接解，不联网。
if (-not $Force -and (Test-Path $cacheZip) -and (Get-Item $cacheZip).Length -gt 10KB) {
    Write-Host "使用本地缓存 $cacheZip（不下载）" -ForegroundColor DarkGray
    Copy-Item $cacheZip $zip -Force
} else {
    Write-Host "下载 rime-wubi @ $($PinnedCommit.Substring(0,7)) ..." -ForegroundColor Yellow
    Write-Host "  $url" -ForegroundColor DarkGray

    # 优先用 curl（PS 5.1 的 Invoke-WebRequest 在本机对 codeload 偶发 TLS 报错）；
    # 没有 curl 再退回 Invoke-WebRequest。
    $curl = (Get-Command curl.exe -ErrorAction SilentlyContinue)
    if ($curl) {
        & $curl.Source -L --fail --ssl-no-revoke -o $zip $url
        if ($LASTEXITCODE -ne 0) {
            Write-Host "ERROR: 下载失败（curl exit=$LASTEXITCODE）。检查网络/代理，或手动下载后解到 $dest" -ForegroundColor Red
            exit 1
        }
    } else {
        try {
            Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
        } catch {
            Write-Host "ERROR: 下载失败：$($_.Exception.Message)" -ForegroundColor Red
            exit 1
        }
    }

    # 下载成功就落一份 zip 缓存，下次目录被删也不必重下。
    try {
        if (-not (Test-Path $cacheDir)) { New-Item $cacheDir -ItemType Directory -Force | Out-Null }
        Copy-Item $zip $cacheZip -Force
        Write-Host "  已缓存到 $cacheZip" -ForegroundColor DarkGray
    } catch {
        Write-Host "  WARNING: zip 缓存写入失败（不影响本次构建）：$($_.Exception.Message)" -ForegroundColor Yellow
    }
}

if (-not (Test-Path $zip) -or (Get-Item $zip).Length -lt 10KB) {
    Write-Host "ERROR: 压缩包异常（$(if (Test-Path $zip) { (Get-Item $zip).Length } else { 0 }) B）" -ForegroundColor Red
    exit 1
}

Write-Host "解压..." -ForegroundColor Yellow
Expand-Archive -LiteralPath $zip -DestinationPath $work -Force

# zip 内顶层目录名是 rime-wubi-<sha>
$inner = Get-ChildItem -LiteralPath $work -Directory | Where-Object { $_.Name -like "rime-wubi-*" } | Select-Object -First 1
if (-not $inner) {
    Write-Host "ERROR: 压缩包结构不符（找不到 rime-wubi-* 顶层目录）" -ForegroundColor Red
    exit 1
}

# 旧目录可能是曾经的 submodule（含 .git 文件）；整个换掉，避免残留 submodule 状态。
if (Test-Path $dest) {
    Get-ChildItem -LiteralPath $dest -Recurse -Force -ErrorAction SilentlyContinue |
        ForEach-Object { try { $_.Attributes = 'Normal' } catch { } }
    Remove-Item -LiteralPath $dest -Recurse -Force
}
Move-Item -LiteralPath $inner.FullName -Destination $dest

Set-Content -LiteralPath $marker -Value $PinnedCommit -Encoding ascii
Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
# 注意：临时 zip 删掉，缓存 zip（$cacheZip）保留——它是第二级缓存。
Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue

$count = (Get-ChildItem -LiteralPath $dest -Recurse -File | Where-Object { $_.Name -ne '.fetched-commit' } | Measure-Object).Count
Write-Host "完成：$dest（$count 个文件）" -ForegroundColor Green
