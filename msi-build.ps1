# MSI build script
#
# 用法：
#   .\msi-build.ps1                  # CPU 包（默认，target\release）
#   .\msi-build.ps1 -Gpu             # CUDA 包（speech-cuda feature + target-cuda\release）
#   .\msi-build.ps1 -Gpu -SherpaLibDir "C:\path\to\sherpa-cuda\lib"
#
# CUDA 包与 CPU 包**必须分开构建、分开分发**：两者的 onnxruntime.dll 同名不同体
# （CUDA 版 15.5MB / CPU 版 17MB），装到一个目录里会互相覆盖。CUDA 包只多带
# 一个 onnxruntime_providers_cuda.dll（~255MB）；cuBLAS/cuDNN 不打包（~1GB），
# 要求机器上已有 CUDA 13 运行库，缺了会自动回退 CPU（见 rebuild.ps1 的说明）。

param(
    [string]$Version = "",
    [switch]$Gpu,
    [string]$SherpaLibDir = ""
)

$ErrorActionPreference = "Stop"

# Add WiX v3.14 to PATH
$env:PATH += ";C:\Program Files (x86)\WiX Toolset v3.14\bin"

# clang 也要在 PATH 上：libquickjs-ng-sys 的 build.rs 在 Windows 上硬编码用 clang 编
# quickjs（LIBCLANG_PATH 只给 bindgen 用，cc 找不到编译器照样失败）。
$llvmBin = $env:LIBCLANG_PATH
if ([string]::IsNullOrEmpty($llvmBin)) { $llvmBin = "C:\Program Files\LLVM\bin" }
if ((Test-Path (Join-Path $llvmBin "clang.exe")) -and -not (($env:PATH -split ';') -contains $llvmBin)) {
    $env:PATH = "$llvmBin;$env:PATH"
} elseif (-not (Get-Command clang.exe -ErrorAction SilentlyContinue)) {
    Write-Host "WARNING: clang.exe not found (libquickjs-ng-sys needs it to build quickjs)." -ForegroundColor Yellow
}

# 同理：librime-lua 插件不在位时，打出来的 MSI 里 rime.dll 就没有 lua 组件。
# 上游仓已由 libximecore 更名为 libimedesktop，两个名字都探（旧 clone 兼容）。
$coreRoot = @("..\libimedesktop", "..\libximecore") |
    ForEach-Object { Join-Path $PSScriptRoot $_ } |
    Where-Object { Test-Path (Join-Path $_ "librime\Cargo.toml") } |
    Select-Object -First 1
if (-not $coreRoot) { $coreRoot = Join-Path $PSScriptRoot "..\libimedesktop" }
$luaPlugin = Join-Path $coreRoot "librime\plugins\lua"
if (-not (Test-Path (Join-Path $luaPlugin "CMakeLists.txt"))) {
    Write-Host "WARNING: librime-lua 插件未就绪（$luaPlugin 不存在）" -ForegroundColor Yellow
    Write-Host "  rime.dll 将不含 lua 组件；依赖 lua 的方案会缺功能。" -ForegroundColor Yellow
}

# CUDA 包：定位 sherpa-onnx 的 CUDA 版运行库目录（build.rs 会从这里取 DLL），
# 并把 cargo 目标目录切到 CUDA 专用目录（与 CPU 包产物隔离，不能混）。
#
# 目标根目录不写死：本机把 `[build] target-dir` 放在全局 ~/.cargo/config.toml（所有仓库
# 共用一个目录），脚本问 cargo 要实际路径；没有全局配置时（CI）自然是仓库内 target\。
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

$TargetDir = Join-Path $cargoTarget 'release'
$WithCudaDlls = 0
if ($Gpu) {
    $WithCudaDlls = 1
    if ($SherpaLibDir -eq "") {
        $archives = Join-Path $HOME ".cargo\sherpa-archives"
        $candidate = Get-ChildItem -Path $archives -Directory -Filter "*cuda*" -ErrorAction SilentlyContinue |
            ForEach-Object { Join-Path $_.FullName "lib" } |
            Where-Object { Test-Path (Join-Path $_ "onnxruntime_providers_cuda.dll") } |
            Select-Object -First 1
        if ($candidate) { $SherpaLibDir = $candidate }
    }
    if ($SherpaLibDir -eq "" -or -not (Test-Path (Join-Path $SherpaLibDir "onnxruntime_providers_cuda.dll"))) {
        Write-Host "找不到 CUDA 版 sherpa-onnx 运行库（需要 onnxruntime_providers_cuda.dll）。" -ForegroundColor Red
        Write-Host "请先按 rebuild.ps1 的说明下载 CUDA 归档，或用 -SherpaLibDir 指定 lib 目录。" -ForegroundColor Red
        exit 1
    }
    $env:SHERPA_ONNX_LIB_DIR = $SherpaLibDir
    $env:CARGO_TARGET_DIR = "$cargoTarget-cuda"
    $TargetDir = Join-Path $env:CARGO_TARGET_DIR 'release'
    Write-Host "CUDA 包：运行库 $SherpaLibDir" -ForegroundColor Cyan
}

# Auto-detect version from Cargo.toml
if ($Version -eq "") {
    $cargoTomlContent = Get-Content "Cargo.toml" -Raw
    if ($cargoTomlContent -match 'version\s*=\s*"([^"]+)"') {
        $Version = $matches[1]
    } else {
        $Version = "0.1.0"
    }
}

Write-Host "Building XimeYao (曦码·曜) MSI v$Version..." -ForegroundColor Cyan

# CUDA 包用不同文件名：两个包同版本号，混在一起会分不清哪个是哪个。
$MsiName = "ximeyao-$Version-x86_64$(if ($Gpu) { '-cuda' })"

# 1. Build release
Write-Host "Step 1: Building release..." -ForegroundColor Yellow
if ($Gpu) {
    cargo build --release --quiet --features speech-cuda
} else {
    cargo build --release --quiet
}
if ($LASTEXITCODE -ne 0) {
    Write-Host "Build failed!" -ForegroundColor Red
    exit 1
}

# 1.5. Copy rime.dll from libximecore git dep to $TargetDir
Write-Host "Step 1.5: Copying rime.dll..." -ForegroundColor Yellow
$rimeDll = Join-Path $librimeRoot "dist\lib\rime.dll"
if (Test-Path $rimeDll) {
    Copy-Item $rimeDll "$TargetDir\rime.dll" -Force
    Write-Host "  rime.dll copied"
} else {
    Write-Warning "rime.dll not found at $rimeDll"
}

# 2. 不再分发 librime 自带 minimal 示例（cangjie5 / luna_pinyin / essay.txt
#    等会混入用户 rime 目录）；rime-wubi（user-data/）自包含。data/ 已从
#    WiX 里移除（空目录会让 heat 报 HEAT5053，并留下旧的 data.wxs 被 light 误用）。

# 2.5. Copy user schema files (to user-data/, deployed to %APPDATA% on first run)
Write-Host "Step 2.5: Copying user schema files..." -ForegroundColor Yellow
if (Test-Path "$TargetDir\user-data") {
    Remove-Item "$TargetDir\user-data" -Recurse -Force
}

$files = Get-ChildItem -Path "rime-wubi" -Recurse -File | Where-Object {
    $dir = $_.DirectoryName
    $name = $_.Name
    -not ($dir -like "*\.git*") -and
    -not ($dir -like "*\.github*") -and
    -not ($dir -like "*imgs*") -and
    -not ($name -like "*.md") -and
    -not ($name -like ".gitignore") -and
    -not ($name -like "macOS-*") -and
    -not ($name -like "*.command") -and
    -not ($name -like "LICENSE") -and
    -not ($name -like "squirrel.custom.yaml") -and
    -not ($name -like "trime.custom.yaml")
}

foreach ($file in $files) {
    $relativePath = $file.FullName.Substring($PWD.Path.Length + "rime-wubi".Length + 2)
    $destPath = "$TargetDir\user-data\$relativePath"
    $destDir = Split-Path -Parent $destPath
    if (-not (Test-Path $destDir)) {
        New-Item $destDir -ItemType Directory -Force | Out-Null
    }
    Copy-Item $file.FullName $destPath -Force
}

# 3. Copy resources
Write-Host "Step 3: Copying resources..." -ForegroundColor Yellow
if (Test-Path "$TargetDir\resources") {
    Remove-Item "$TargetDir\resources" -Recurse -Force
}
Copy-Item "resources" "$TargetDir\resources" -Recurse

# 4. Harvest user-data and resources
Write-Host "Step 4: Harvesting user-data and resources..." -ForegroundColor Yellow
heat dir "$TargetDir\user-data" -o "crates\winxime-server\wix\userdata.wxs" -dr UserDataFolder -cg UserDataFiles -var var.UserDataDir -sreg -srd -ag
if ($LASTEXITCODE -ne 0) {
    Write-Host "heat (user-data) failed!" -ForegroundColor Red
    exit 1
}
heat dir "$TargetDir\resources" -o "crates\winxime-server\wix\resources.wxs" -dr ResourcesFolder -cg ResourcesFiles -var var.ResourcesDir -sreg -srd -ag
if ($LASTEXITCODE -ne 0) {
    Write-Host "heat (resources) failed!" -ForegroundColor Red
    exit 1
}

# 5. Compile with candle
Write-Host "Step 5: Compiling WiX sources..." -ForegroundColor Yellow
if (-not (Test-Path $wixDir)) {
    New-Item $wixDir -ItemType Directory -Force | Out-Null
}

candle -arch x64 "crates\winxime-server\wix\main.wxs" "crates\winxime-server\wix\userdata.wxs" "crates\winxime-server\wix\resources.wxs" `
    -ext WixUIExtension -ext WixUtilExtension `
    "-dCargoTargetBinDir=$TargetDir" `
    "-dUserDataDir=$TargetDir\user-data" `
    "-dResourcesDir=$TargetDir\resources" `
    "-dWithCudaDlls=$WithCudaDlls" `
    "-dVersion=$Version" `
    -out "$wixDir\"

if ($LASTEXITCODE -ne 0) {
    Write-Host "Candle failed!" -ForegroundColor Red
    exit 1
}

# 6. Link with light
Write-Host "Step 6: Linking MSI..." -ForegroundColor Yellow
light "$wixDir\main.wixobj" "$wixDir\userdata.wixobj" "$wixDir\resources.wixobj" `
    -ext WixUIExtension -ext WixUtilExtension `
    -cultures:zh-CN `
    -loc "crates\winxime-server\wix\zh-cn.wxl" `
    -out "$wixDir\$MsiName.msi"

if ($LASTEXITCODE -ne 0) {
    Write-Host "Light failed!" -ForegroundColor Red
    exit 1
}

# 7. Check result
$msiPath = "$wixDir\$MsiName.msi"
if (Test-Path $msiPath) {
    $msi = Get-Item $msiPath
    Write-Host ""
    Write-Host "Success: $($msi.FullName)" -ForegroundColor Green
    Write-Host "Size: $([math]::Round($msi.Length / 1MB, 2)) MB" -ForegroundColor White
    Write-Host ""
    Write-Host "Install: msiexec /i $($msi.FullName)" -ForegroundColor Yellow
    if ($Gpu) {
        Write-Host "目标机要求：CUDA 13 运行库（cuBLAS）+ cuDNN 9；缺库时语音识别自动回退 CPU。" -ForegroundColor Yellow
        Write-Host "（本包与 CPU 包不能混装：onnxruntime.dll 同名不同体。详见 README「GPU 加速包」。）" -ForegroundColor Yellow
    }
} else {
    Write-Host "MSI build failed!" -ForegroundColor Red
    exit 1
}