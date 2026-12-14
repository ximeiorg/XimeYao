param(
    [string]$Version = "",
    [switch]$Sign,
    [switch]$Register,
    [switch]$InstallUnsigned,
    # 二进制来源目录。CUDA 包构建在独立目标目录（CPU 目录的兄弟 `-cuda`，见 rebuild.ps1 -Gpu）：
    # 两种预编译包的 onnxruntime.dll 同名（CPU 16.97MB / CUDA 15.53MB），
    # 放同一目录会互相覆盖、链错运行库。
    # 留空 = 由 cargo 报出来的 target_directory 推导（本机统一在 D:\cargo-target）。
    [string]$TargetDir = ""
)

$ErrorActionPreference = "Continue"

# 锚定仓库根目录（脚本可从任意 cwd 调用，例如被提权重启的 rebuild.ps1 调用时进程 cwd 是 system32）。
# 注意：Set-Location 只改 PowerShell 当前位置（cmdlet/外部 exe 用它）；
# [System.IO.File] 等 .NET API 读进程级 cwd，必须用 SetCurrentDirectory 单独设置。
Set-Location -LiteralPath $PSScriptRoot
[System.IO.Directory]::SetCurrentDirectory($PSScriptRoot)

# 目标目录一律问 cargo（本机全局 ~/.cargo/config.toml 把 target-dir 统一到了共享目录）。
# 不写死 `target\`：统一之后那是个不存在的路径，问题会以"找不到 winxime-server.exe"的形式
# 在打包最后一步才暴露。没有全局配置时（CI）cargo 返回仓库内 target\。
#
# cargo 可能不在提权进程的 PATH 上（UAC 新进程不一定继承调用者会话的 PATH），
# `& cargo` 抛 CommandNotFound 会被 `2>$null` 吞掉、$LASTEXITCODE 还停在旧值，
# 于是静默回落到仓库内 target\ —— 先在 PATH 与 %USERPROFILE%\.cargo\bin 里定下绝对路径。
$cargoExe = (Get-Command cargo -ErrorAction SilentlyContinue).Source
if (-not $cargoExe) {
    foreach ($cand in @("$env:USERPROFILE\.cargo\bin\cargo.exe", "$env:CARGO_HOME\bin\cargo.exe")) {
        if ($cand -and (Test-Path $cand)) { $cargoExe = $cand; break }
    }
}
# 目标目录（仅当调用方没传 -TargetDir 时才需要）：
#   1) 环境变量 CARGO_TARGET_DIR（rebuild.ps1 在构建前会显式设成同一个目录，子进程直接继承）
#   2) %CARGO_HOME%/config.toml 或 ~/.cargo/config.toml 的 `[build] target-dir`
#   3) 都没有才回落仓库内 target\
# 不用 `cargo metadata` 问：那是另一个进程，环境未必与调用者一致，实测出现过"构建写进
# D:\cargo-target、脚本却去仓库内 target\ 找产物"的错位。
$cargoTarget = $null
if ($env:CARGO_TARGET_DIR) {
    $cargoTarget = $env:CARGO_TARGET_DIR
} else {
    $configs = @()
    if ($env:CARGO_HOME) { $configs += (Join-Path $env:CARGO_HOME 'config.toml') }
    if ($env:USERPROFILE) { $configs += (Join-Path $env:USERPROFILE '.cargo\config.toml') }
    if ($env:HOME) { $configs += (Join-Path $env:HOME '.cargo\config.toml') }
    foreach ($cfg in ($configs | Select-Object -Unique)) {
        if (-not (Test-Path $cfg)) { continue }
        $hit = Select-String -Path $cfg -Pattern '^\s*target-dir\s*=\s*"([^"]+)"' -ErrorAction SilentlyContinue |
            Select-Object -Last 1
        if ($hit) { $cargoTarget = $hit.Matches[0].Groups[1].Value -replace '\\\\', '\'; break }
    }
}
if (-not $cargoTarget) { $cargoTarget = Join-Path $PSScriptRoot 'target' }
if ($TargetDir -eq "") { $TargetDir = Join-Path $cargoTarget 'release' }

# Auto-detect version from Cargo.toml
if ($Version -eq "") {
    $cargoTomlContent = Get-Content "Cargo.toml" -Raw
    if ($cargoTomlContent -match 'version\s*=\s*"([^"]+)"') {
        $Version = $matches[1]
    } else {
        $Version = "0.1.0"
    }
}

$parts = $Version.Split('.')
$msixVersion = "{0}.{1}.{2}.0" -f $parts[0], $parts[1], $parts[2]

Write-Host "Building XimeYao (曦码·曜) MSIX v$msixVersion..." -ForegroundColor Cyan

$packageDir = Join-Path $cargoTarget 'msix-pkg'
# 清理历史让位目录（无占用即删；仍被映射中的旧 DLL 占用则静默跳过，重启后可清）
Get-ChildItem $cargoTarget -Directory -Filter "msix-pkg.old-*" -ErrorAction SilentlyContinue |
    Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
if (Test-Path $packageDir) {
    try {
        Remove-Item $packageDir -Recurse -Force -ErrorAction Stop
    } catch {
        # 旧包中的 winxime_tsf.dll 可能仍被正在使用输入法的宿主进程映射：
        # 映射中的文件不允许删除/覆盖，但允许改名——整目录改名让位后重建，
        # 新进程加载新文件，旧进程继续用映射中的旧映像，重启后可清。
        $aside = "$packageDir.old-$([DateTime]::Now.ToString('yyyyMMddHHmmss'))"
        if (Move-Item $packageDir $aside -Force -ErrorAction SilentlyContinue) {
            Write-Host "旧包目录被占用，已改名让位: $aside" -ForegroundColor Yellow
        } else {
            Write-Warning "旧包目录无法腾空，将直接在原目录覆盖暂存"
        }
    }
}

New-Item "$packageDir\assets" -ItemType Directory -Force | Out-Null
New-Item "$packageDir\resources" -ItemType Directory -Force | Out-Null

# 1. Copy binaries
Write-Host "Step 1: Copying binaries..." -ForegroundColor Yellow
Write-Host "  来源目录: $TargetDir" -ForegroundColor DarkGray
# 先确认来源目录里真有产物：否则下面四行 Copy-Item 会连着报四条「找不到路径」，
# 真正的信息（来源目录选错了）被淹没。
if (-not (Test-Path (Join-Path $TargetDir 'winxime-server.exe'))) {
    Write-Host "ERROR: $TargetDir 下没有 winxime-server.exe —— 二进制来源目录不对。" -ForegroundColor Red
    Write-Host "       现在解析到的来源: $TargetDir" -ForegroundColor Yellow
    Write-Host "       目标目录来自 cargo metadata 的 target_directory；请先在仓库根跑：" -ForegroundColor Yellow
    Write-Host "         cargo metadata --no-deps --format-version 1" -ForegroundColor Yellow
    Write-Host "       核对里面的 target_directory，再确认该目录下已有 release 构建产物。" -ForegroundColor Yellow
    exit 1
}
Copy-Item "$TargetDir\winxime-server.exe" $packageDir
Copy-Item "$TargetDir\winxime_tsf.dll" $packageDir
Copy-Item "$TargetDir\winxime-setup.exe" $packageDir
Copy-Item "$TargetDir\winxime-tsf-register.exe" $packageDir
$rimeDll = "$TargetDir\rime.dll"
if (Test-Path $rimeDll) {
    Copy-Item $rimeDll $packageDir
} else {
    Write-Warning "rime.dll not found at $TargetDir, copying from libimedesktop..."
    $json = if ($cargoExe) { (& $cargoExe metadata --format-version 1 2>$null) | ConvertFrom-Json } else { $null }
    $pkg = $json.packages | Where-Object { $_.name -eq 'librime-sys2' }
    if (-not $pkg) { Write-Error "librime-sys2 not found"; exit 1 }
    $manifestPath = $pkg.manifest_path
    # <上游仓根>/crates/librime-sys2/Cargo.toml → 上溯三级即仓根（git 检出路径与本地 clone 同构）。
    $upstreamRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $manifestPath))
    $srcDll = Join-Path $upstreamRoot "librime\dist\lib\rime.dll"
    if (-not (Test-Path $srcDll)) { Write-Error "rime.dll not found at $srcDll"; exit 1 }
    Copy-Item $srcDll $rimeDll -Force
    Copy-Item $rimeDll $packageDir
}

# 1.5. 语音运行库
#
# 语音后端已经换成 candle（`xime-infer` + `xime-speech-service`，见 D-017/D-022）：
# **不再链接 sherpa-onnx**，所以标准构建产物里没有 sherpa-onnx-c-api.dll /
# onnxruntime.dll，这一步以前硬性要求它们、缺了直接 exit，等于把 candle 构建判成失败。
#
# 现在按"二进制到底要不要"来决定：读 winxime-server.exe 的导入表字符串，
# 真要 sherpa 才当硬依赖；不要就只提示一句。CUDA 分包多出来的 provider DLL
# 若存在仍一并带上（同一份脚本管两种包）。
Write-Host "Step 1.5: Copying speech runtime DLLs..." -ForegroundColor Yellow
function Test-BinaryReferences {
    param([string]$Path, [string]$Needle)
    if (-not (Test-Path $Path)) { return $false }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $needleBytes = [System.Text.Encoding]::ASCII.GetBytes($Needle)
    $limit = $bytes.Length - $needleBytes.Length
    for ($i = 0; $i -le $limit; $i++) {
        if ($bytes[$i] -ne $needleBytes[0]) { continue }
        $match = $true
        for ($j = 1; $j -lt $needleBytes.Length; $j++) {
            if ($bytes[$i + $j] -ne $needleBytes[$j]) { $match = $false; break }
        }
        if ($match) { return $true }
    }
    return $false
}
$needsSherpa = Test-BinaryReferences -Path "$TargetDir\winxime-server.exe" -Needle "sherpa-onnx-c-api.dll"
$mandatoryDlls = if ($needsSherpa) { @("sherpa-onnx-c-api.dll", "onnxruntime.dll") } else { @() }
$optionalDlls = @(
    "onnxruntime_providers_shared.dll",
    "sherpa-onnx-cxx-api.dll",
    "onnxruntime_providers_cuda.dll"
)
foreach ($dll in $mandatoryDlls) {
    $srcDll = "$TargetDir\$dll"
    if (-not (Test-Path $srcDll)) { Write-Error "语音运行库缺失：$srcDll（这个二进制链接了 sherpa-onnx，却没带运行库）"; exit 1 }
    Copy-Item $srcDll $packageDir
}
foreach ($dll in $optionalDlls) {
    $srcDll = "$TargetDir\$dll"
    if (Test-Path $srcDll) { Copy-Item $srcDll $packageDir }
}
if (-not $needsSherpa) {
    Write-Host "  winxime-server 不引用 sherpa-onnx（candle 后端），跳过 sherpa 运行库" -ForegroundColor DarkGray
}

# 2. data/ 不再分发（librime\data\minimal 的示例方案与语料会混入用户 rime
#    目录）。rime-wubi（user-data/）自包含全部所需文件（default.yaml /
#    symbols.yaml 均有），server 的 ensure_rime_data 会跳过不存在的 data/。
#    旧包目录可能因文件占用无法整目录腾空，单独把残留 data/ 再清一次，避免
#    rebuild 后仍用旧 data 当 seed。
if (Test-Path "$packageDir\data") {
    Remove-Item "$packageDir\data" -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path "$packageDir\data") {
        Write-Warning "旧 data/ 未能删除；本次包仍会优先使用 user-data seed，请关闭占用后重试"
    }
}

# 3. rime-wubi 方案文件（构建时下载，不再用 submodule）
Write-Host "Step 3: Copying rime-wubi data..." -ForegroundColor Yellow
$rimeWubiDir = Join-Path $PSScriptRoot 'rime-wubi'
if (-not (Test-Path (Join-Path $rimeWubiDir 'default.yaml'))) {
    Write-Host "  rime-wubi 不在位，先下载（固定提交，见 scripts/fetch-rime-wubi.ps1）" -ForegroundColor DarkGray
    # 用独立进程调用：脚本里的 exit N 不会连带结束本脚本，退出码也干净。
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'scripts\fetch-rime-wubi.ps1') -RepoRoot $PSScriptRoot
    if (-not (Test-Path (Join-Path $rimeWubiDir 'default.yaml'))) {
        Write-Host "ERROR: rime-wubi 下载失败（exit=$LASTEXITCODE），无法打包方案文件。" -ForegroundColor Red
        exit 1
    }
}
New-Item "$packageDir\user-data" -ItemType Directory -Force | Out-Null
$rimeWubiFiles = Get-ChildItem -Path $rimeWubiDir -Recurse -File | Where-Object {
    $dir = $_.DirectoryName
    $name = $_.Name
    -not ($dir -like "*\.git*") -and
    -not ($dir -like "*\.github*") -and
    -not ($dir -like "*imgs*") -and
    -not ($name -like "*.md") -and
    -not ($name -like ".gitignore") -and
    -not ($name -like ".fetched-commit") -and
    -not ($name -like "macOS-*") -and
    -not ($name -like "*.command") -and
    -not ($name -like "LICENSE") -and
    -not ($name -like "squirrel.custom.yaml") -and
    -not ($name -like "trime.custom.yaml")
}
foreach ($file in $rimeWubiFiles) {
    $relativePath = $file.FullName.Substring($rimeWubiDir.Length + 1)
    $destPath = "$packageDir\user-data\$relativePath"
    $destDir = Split-Path -Parent $destPath
    if (-not (Test-Path $destDir)) { New-Item $destDir -ItemType Directory -Force | Out-Null }
    Copy-Item $file.FullName $destPath -Force
}

# 4. Copy resources
Write-Host "Step 4: Copying resources..." -ForegroundColor Yellow
Copy-Item "resources\*" "$packageDir\resources" -Recurse

# 5. Copy MSIX assets (logos, manifest)
Write-Host "Step 5: Copying MSIX assets..." -ForegroundColor Yellow
Copy-Item "crates\winxime-server\msix\assets\*" "$packageDir\assets"
$manifest = Get-Content "crates\winxime-server\msix\AppxManifest.xml" -Raw -Encoding UTF8
$manifest = $manifest.Replace('{{VERSION}}', $msixVersion)
$utf8Bom = New-Object System.Text.UTF8Encoding($true)
[System.IO.File]::WriteAllText("$packageDir\AppxManifest.xml", $manifest, $utf8Bom)

# Find MakeAppx.exe and SignTool.exe
$kitRoot = "${env:ProgramFiles(x86)}\Windows Kits\10\bin"
$makeAppx = Get-ChildItem "$kitRoot\*\x64\MakeAppx.exe" | Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName
if (-not $makeAppx) { Write-Error "MakeAppx.exe not found"; exit 1 }
$signTool = Get-ChildItem "$kitRoot\*\x64\SignTool.exe" | Sort-Object FullName -Descending | Select-Object -First 1 -ExpandProperty FullName

if ($Register) {
    Write-Host "Registering for development..." -ForegroundColor Yellow
    # 停掉包内进程，避免移除旧注册时文件被占用（rebuild.ps1 已先停，这里是独立调用时的兜底）。
    # 注意：不能直接 Get-Process | Stop-Process——无匹配进程时管道为空，
    # Stop-Process 的必选参数 Id 会进入交互式提示（-ErrorAction 压不住）。
    $staleProcesses = Get-Process -Name "winxime-server", "winxime-setup" -ErrorAction SilentlyContinue
    if ($staleProcesses) {
        $staleProcesses | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
    }

    # 同版本重复注册会被 0x80073CFB 拒绝（ERROR_PACKAGE_ALREADY_INSTALLED，禁止重装已安装的包）。
    # 开发循环版本号不变，所以先按 manifest 的 Identity.Name 移除旧注册，再重新注册。
    # 注意：manifest 带默认 XML 命名空间，PowerShell 的 XML 适配器用 .Package.Identity 属性
    # 路径取不到节点（返回 null），必须用 local-name() 的命名空间无关 XPath。
    $identityNode = Select-Xml -Path "$packageDir\AppxManifest.xml" -XPath "//*[local-name()='Identity']" |
        Select-Object -First 1
    $identityName = $identityNode.Node.Name
    if ([string]::IsNullOrEmpty($identityName)) {
        Write-Host "无法从 AppxManifest.xml 解析 Identity.Name！" -ForegroundColor Red
        exit 1
    }
    Get-AppxPackage -Name $identityName -ErrorAction SilentlyContinue |
        Remove-AppxPackage -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1

    Add-AppxPackage -Register "$packageDir\AppxManifest.xml" -Verbose
    if (-not $?) {
        Write-Host "Appx registration failed!" -ForegroundColor Red
        exit 1
    }

    # 松散文件注册会给包目录打 Low 完整性标签（WindowsApps 的防篡改语义）；
    # 而进程会继承**镜像文件**的标签：从该目录直接启动 exe 会变成 Low IL，
    # 连 %APPDATA% 都写不了（日志/注册表/用户词典全部「拒绝访问」）。
    # 开发布局必须把可执行文件抬回 Medium；真实 MSIX 走 AppModel 激活，
    # 由系统给 Medium/FullTrust，不受此影响。
    # tsf-register 需要写 HKLM，单独抬到 High（rebuild 以管理员运行它）。
    foreach ($exe in @("winxime-server.exe", "winxime-setup.exe")) {
        $exePath = Join-Path $packageDir $exe
        if (Test-Path $exePath) {
            icacls $exePath /setintegritylevel Medium | Out-Null
        }
    }
    $registerPath = Join-Path $packageDir "winxime-tsf-register.exe"
    if (Test-Path $registerPath) {
        icacls $registerPath /setintegritylevel High | Out-Null
    }

    # 注意：-Register 是松散文件注册，注册的包内容直接指向暂存目录（=$packageDir），
    # 不能删除该目录（相当于安装后的 WindowsApps 目录常驻磁盘）。
    Write-Host "Development registration complete! Package layout kept at $packageDir" -ForegroundColor Green
    return
}

# Create MSIX
Write-Host "Step 6: Creating MSIX package..." -ForegroundColor Yellow
$wixDir = Join-Path $cargoTarget 'wix'
if (-not (Test-Path $wixDir)) { New-Item $wixDir -ItemType Directory -Force | Out-Null }
$msixPath = Join-Path $wixDir "ximeyao-$Version-x86_64.msix"
# /o = 覆盖已存在的同名包。不加的话 MakeAppx 会**停下来等"是否覆盖"的输入**，
# 从脚本里调用就是无限挂起（第一次打包成功、第二次就卡死，现象像死循环）。
& $makeAppx pack /d $packageDir /p $msixPath /l /o
if ($LASTEXITCODE -ne 0) { Write-Error "MakeAppx failed"; exit 1 }

# Install unsigned (for testing without signing)
if ($InstallUnsigned) {
    Write-Host "Installing unsigned MSIX (AllowUnsigned)..." -ForegroundColor Yellow
    Add-AppxPackage -AllowUnsigned -Path $msixPath -Verbose
    Remove-Item $packageDir -Recurse -Force
    Write-Host "Installation complete!" -ForegroundColor Green
    return
}

# Sign (optional)
if ($Sign) {
    Write-Host "Step 7: Signing MSIX..." -ForegroundColor Yellow
    $cert = Get-ChildItem "Cert:\CurrentUser\My" | Where-Object { $_.Subject -eq "CN=XimeOrg" } | Select-Object -First 1
    if (-not $cert) {
        $cert = New-SelfSignedCertificate -Type Custom -Subject "CN=XimeOrg" -KeyUsage DigitalSignature -TextExtension @("2.5.29.37={text}1.3.6.1.5.5.7.3.3") -CertStoreLocation "Cert:\CurrentUser\My" -NotAfter (Get-Date).AddYears(3)
        Write-Host "  Created new self-signed certificate" -ForegroundColor Yellow
    }

    $inRoot = Get-ChildItem "Cert:\CurrentUser\Root" | Where-Object { $_.Subject -eq "CN=XimeOrg" } | Select-Object -First 1
    if (-not $inRoot) {
        $certPath = Join-Path $env:TEMP "XimeOrg.cer"
        Export-Certificate -Cert $cert -FilePath $certPath -Type CERT | Out-Null
        Import-Certificate -FilePath $certPath -CertStoreLocation "Cert:\CurrentUser\Root" | Out-Null
        Remove-Item $certPath -Force
        Write-Host "  Certificate installed to Trusted Root" -ForegroundColor Yellow
    }

    if ($signTool) {
        & $signTool sign /fd SHA256 /a /s My /n "XimeOrg" $msixPath
        Write-Host "Signed with self-signed certificate" -ForegroundColor Green
    } else {
        Write-Warning "SignTool not found, skipping signing"
    }
}

# Result
Write-Host ""
Write-Host "Success: $((Get-Item $msixPath).FullName)" -ForegroundColor Green
Write-Host "Size: $([math]::Round((Get-Item $msixPath).Length / 1MB, 2)) MB" -ForegroundColor White

Remove-Item $packageDir -Recurse -Force
