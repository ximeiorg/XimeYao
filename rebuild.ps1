# Rebuild Xime and test with the real install effect (MSIX development registration).
#
# Flow mirrors msix-bundle.ps1 -Register, so testing happens against the exact
# layout that gets installed:
#   1. build release (windows_subsystem -> no console window)
#   2. stage install layout to target\msix-pkg (binaries + rime.dll + user-data + resources)
#   3. Add-AppxPackage -Register (loose-file development registration = install effect)
#   4. start winxime-server.exe from the staged layout (same as MSI's StartServer action)
#
# Notes:
#   - Auto-elevates via UAC (the server self-registers the TSF DLL, which writes HKLM).
#   - target\msix-pkg must stay on disk: the registered package points at that folder
#     (it plays the role of C:\Program Files\WindowsApps for a real install).
#   - User data lives in %APPDATA%\Xime and persists across rebuilds, like a real install.
#   - Logs: %TEMP%\winxime\*.log
#
# 用法：
#   .\rebuild.ps1                        # CPU 包（默认，语音识别走 CPU 推理）
#   .\rebuild.ps1 -Gpu                   # CUDA 包（GPU 加速；需 CUDA 13 运行库的 cuBLAS）
#   .\rebuild.ps1 -Gpu -SherpaLibDir <path>
# CUDA 包额外要求：机器上有 CUDA 13 运行库（cublas64_13.dll + cublasLt64_13.dll）
# 与 cuDNN 9；缺库时 server 会**自动回退 CPU**（日志里有 warn），不会崩。
# 详见 DECISIONS.md「CUDA 包」相关条目。

param(
    # 构建 CUDA 加速包（语音识别走 GPU）。与 CPU 包**分目标目录**构建：
    # 两种 sherpa-onnx 预编译包里的 onnxruntime.dll 同名不同物
    # （CPU 16.97MB / CUDA 15.53MB），同一目录会互相覆盖、链错运行库。
    [switch]$Gpu,
    # CUDA 预编译库目录（内含 onnxruntime_providers_cuda.dll）。
    # 留空则在 $HOME\.cargo\sherpa-archives 下自动找带 cuda 的那个包。
    [string]$SherpaLibDir = "",
    # 由非提权实例算好后传进来：提权进程的环境变量可能拿不到 cargo（见下面的说明），
    # 传一个绝对路径过来最稳。手动调用时留空即可。
    [string]$CargoTarget = ""
)

$ErrorActionPreference = "Stop"

# cargo 可能不在**提权进程**的 PATH 上：UAC 启动的新进程不一定继承调用者会话的 PATH，
# `& cargo` 会抛 CommandNotFound，而 `2>$null` 把它吞掉后 $LASTEXITCODE 还停在旧值，
# 于是"取不到目标目录"被静默当成"用仓库内 target\"——最后在暂存那一步报四条
# "找不到 winxime-server.exe"。所以先把 cargo 的绝对路径定下来。
$cargoExe = (Get-Command cargo -ErrorAction SilentlyContinue).Source
if (-not $cargoExe) {
    foreach ($cand in @("$env:USERPROFILE\.cargo\bin\cargo.exe", "$env:CARGO_HOME\bin\cargo.exe")) {
        if ($cand -and (Test-Path $cand)) { $cargoExe = $cand; break }
    }
}

# 目标目录（cargo 的 target_directory）在这里先算出来：提权重启要把结果带过去。
#
# **不再靠 `cargo metadata` 问**：那个子进程读的是"它自己那套环境"（HOME / CARGO_HOME /
# CARGO_TARGET_DIR / PATH），提权实例与调用者会话未必一致，实测出来过"构建写进
# D:\cargo-target、脚本却去仓库内 target\ 找产物"的错位。改成直接读**同一份权威配置**：
#   1) 环境变量 CARGO_TARGET_DIR   2) %CARGO_HOME%/config.toml 或 ~/.cargo/config.toml 的
#   `[build] target-dir`   3) 都没有才回落仓库内 target\
# 并且**把结果写回 CARGO_TARGET_DIR**（见 Step 2），让 cargo 与脚本用死同一个目录。
function Resolve-CargoTargetRoot {
    param([string]$RepoRoot)

    if ($env:CARGO_TARGET_DIR) {
        return @{ Path = $env:CARGO_TARGET_DIR; Source = 'CARGO_TARGET_DIR 环境变量' }
    }
    $configs = @()
    if ($env:CARGO_HOME) { $configs += (Join-Path $env:CARGO_HOME 'config.toml') }
    if ($env:USERPROFILE) { $configs += (Join-Path $env:USERPROFILE '.cargo\config.toml') }
    if ($env:HOME) { $configs += (Join-Path $env:HOME '.cargo\config.toml') }
    foreach ($cfg in ($configs | Select-Object -Unique)) {
        if (-not (Test-Path $cfg)) { continue }
        $hit = Select-String -Path $cfg -Pattern '^\s*target-dir\s*=\s*"([^"]+)"' -ErrorAction SilentlyContinue |
            Select-Object -Last 1
        if ($hit) {
            # TOML 里写的是 "D:\\cargo-target"，字符串里要把双反斜杠还原成单反斜杠。
            $value = $hit.Matches[0].Groups[1].Value -replace '\\\\', '\'
            return @{ Path = $value; Source = $cfg }
        }
    }
    return @{ Path = (Join-Path $RepoRoot 'target'); Source = '无全局配置，回落到仓库内 target\' }
}
if ($CargoTarget -eq "") {
    $resolved = Resolve-CargoTargetRoot -RepoRoot $PSScriptRoot
    $CargoTarget = $resolved.Path
    $CargoTargetSource = $resolved.Source
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    # 自动以管理员重启本脚本：UAC 确认后在新窗口继续执行（-NoExit 保持窗口显示输出）。
    # **参数要原样带过去**：只传 -File 的话提权后 $Gpu 变回默认值，`-Gpu` 会被
    # 静默丢掉（打出来的其实是 CPU 包，而用户以为在验 GPU）。cargo 路径与目标目录同理。
    try {
        $argList = @("-NoExit", "-ExecutionPolicy", "Bypass", "-File", "$PSCommandPath")
        if ($Gpu) { $argList += "-Gpu" }
        if ($SherpaLibDir -ne "") { $argList += @("-SherpaLibDir", $SherpaLibDir) }
        $argList += @("-CargoTarget", $CargoTarget)
        Start-Process powershell.exe -Verb RunAs -ArgumentList $argList | Out-Null
    } catch {
        Write-Host "UAC cancelled; run again to retry." -ForegroundColor Red
        exit 1
    }
    exit
}

# cargo 与 msix-bundle.ps1 都按仓库根目录解析相对路径；提权重启后 cwd 是 System32，统一锚定。
Set-Location -LiteralPath $PSScriptRoot

# 目标目录在脚本最上面就算好了（$CargoTarget，提权时由父实例带过来）。
$cargoTarget = $CargoTarget
if (-not $CargoTargetSource) { $CargoTargetSource = '由父实例传入（提权前已解析）' }
Write-Host "cargo 目标目录: $cargoTarget" -ForegroundColor DarkGray
Write-Host "        来源: $CargoTargetSource" -ForegroundColor DarkGray
if ($cargoTarget -eq (Join-Path $PSScriptRoot 'target')) {
    Write-Host "WARNING: 目标目录回落到仓库内 target\（%USERPROFILE%\.cargo\config.toml 里没有 [build] target-dir）。" -ForegroundColor Yellow
}
if (-not $cargoExe) {
    Write-Host "ERROR: 找不到 cargo.exe（PATH 与 %USERPROFILE%\.cargo\bin 都没有）。" -ForegroundColor Red
    Write-Host "       请从已装 Rust 工具链的终端运行，或把 cargo 目录加进 PATH。" -ForegroundColor Yellow
    exit 1
}

# 文件沙箱探测：server 必须能写 %APPDATA%\Xime（日志/方案注册表/用户词典/剪贴板库）。
# Agent/DSH 的终端常把命令限制在工作区内（workspace-write）：cargo 能写 target/，
# 但 server 一启动就因「拒绝访问」在日志初始化阶段失败，表现为「Server did not start」。
# 提前用探针文件判定，避免把沙箱限制误判成程序 bug。
$probe = Join-Path $env:APPDATA ".xime-rebuild-probe"
try {
    Set-Content -LiteralPath $probe -Value "probe" -Encoding ascii -ErrorAction Stop
    Remove-Item -LiteralPath $probe -Force -ErrorAction Stop
} catch {
    Write-Host "ERROR: 当前终端不能写 $env:APPDATA（文件沙箱或权限限制）。" -ForegroundColor Red
    Write-Host "       server 需要写 $env:APPDATA\Xime（日志/方案注册表/用户词典）；" -ForegroundColor Yellow
    Write-Host "       在受限终端里它会因「拒绝访问」启动失败，这不是程序 bug。" -ForegroundColor Yellow
    Write-Host "       请改用普通管理员 PowerShell / Windows Terminal，或从资源管理器运行本脚本。" -ForegroundColor Yellow
    exit 1
}

# libquickjs-ng-sys 的 build.rs 在非 Android 平台硬编码 `cc.compiler("clang")`：
# clang.exe 必须在 PATH 上，否则 release 构建在 quickjs 这一步直接失败
# （`failed to find tool "clang"`）。`.cargo/config.toml` 里的 LIBCLANG_PATH 只解决
# bindgen 找 libclang.dll，不能让 cc 找到编译器——两件事，别混。
$llvmBin = $env:LIBCLANG_PATH
if ([string]::IsNullOrEmpty($llvmBin)) { $llvmBin = "C:\Program Files\LLVM\bin" }
if ((Test-Path (Join-Path $llvmBin "clang.exe")) -and -not (($env:PATH -split ';') -contains $llvmBin)) {
    $env:PATH = "$llvmBin;$env:PATH"
    Write-Host "LLVM added to PATH: $llvmBin" -ForegroundColor DarkGray
} elseif (-not (Get-Command clang.exe -ErrorAction SilentlyContinue)) {
    Write-Host "WARNING: clang.exe not found (libquickjs-ng-sys needs it to build quickjs)." -ForegroundColor Yellow
}

# librime 只从 `librime/plugins/<name>` 发现插件（上游 action-install-plugins-windows.bat
# 的落点也是这里）。我们用目录联接指向仓库外的 clone，避免改动 librime 源码。
# 缺了不会编译失败，但 rime.dll 里就没有 lua 组件——依赖 lua 的方案会缺功能，所以先提示。
# 上游仓已由 libximecore 更名为 libimedesktop。两个名字都探一遍（旧 clone 没改名也能用），
# 取第一个真的有 librime 子模块的兄弟目录。
$coreRoot = @("..\libimedesktop", "..\libximecore") |
    ForEach-Object { Join-Path $PSScriptRoot $_ } |
    Where-Object { Test-Path (Join-Path $_ "librime\Cargo.toml") } |
    Select-Object -First 1
if (-not $coreRoot) { $coreRoot = Join-Path $PSScriptRoot "..\libimedesktop" }
$luaPlugin = Join-Path $coreRoot "librime\plugins\lua"
if (-not (Test-Path (Join-Path $luaPlugin "CMakeLists.txt"))) {
    Write-Host "WARNING: librime-lua 插件未就绪（$luaPlugin 不存在）" -ForegroundColor Yellow
    Write-Host "  rime.dll 将不含 lua 组件；依赖 lua 的方案（注释格式/农历/计算器等）会缺功能。" -ForegroundColor Yellow
}

$packageDir = Join-Path $cargoTarget 'msix-pkg'

Write-Host "Step 0: Clearing old logs..." -ForegroundColor Yellow
Remove-Item "$env:TEMP\winxime\*.log" -Force -ErrorAction SilentlyContinue

Write-Host "Step 1: Stopping server and setup..." -ForegroundColor Yellow
# 优雅退出：用上一次构建的 server /q（IPC shutdown）；都没有时跳过，稍后强制结束兜底。
foreach ($exe in @(
    (Join-Path $packageDir 'winxime-server.exe'),
    (Join-Path $cargoTarget 'release\winxime-server.exe'),
    (Join-Path $cargoTarget 'debug\winxime-server.exe')
)) {
    if (Test-Path $exe) {
        Start-Process -FilePath $exe -ArgumentList "/q" -Wait -ErrorAction SilentlyContinue
        break
    }
}
# setup 也要停：暂存目录被占用会导致复制失败。
# 注意：不能直接 Get-Process | Stop-Process——无匹配进程时管道为空，
# Stop-Process 的必选参数 Id 会进入交互式提示（-ErrorAction 压不住）。
$staleProcesses = Get-Process -Name "winxime-server", "winxime-setup" -ErrorAction SilentlyContinue
if ($staleProcesses) {
    $staleProcesses | Stop-Process -Force -ErrorAction SilentlyContinue
}
Start-Sleep -Seconds 2

# CUDA 包：定位预编译库目录 → 独立目标目录 → 带 feature 构建。
$stageDir = Join-Path $cargoTarget 'release'
if ($Gpu) {
    if ($SherpaLibDir -eq "") {
        # 与 .cargo\config.toml 的 SHERPA_ONNX_ARCHIVE_DIR 保持同一约定；
        # [env] 只对 cargo 生效，这里自己找（accel 包目录名里带 cuda）。
        $archiveRoot = "$HOME\.cargo\sherpa-archives"
        $candidate = Get-ChildItem $archiveRoot -Directory -Filter "*cuda*" -ErrorAction SilentlyContinue |
            ForEach-Object { Join-Path $_.FullName "lib" } |
            Where-Object { Test-Path (Join-Path $_ "onnxruntime_providers_cuda.dll") } |
            Select-Object -First 1
        $SherpaLibDir = $candidate
    }
    if ([string]::IsNullOrEmpty($SherpaLibDir) -or -not (Test-Path $SherpaLibDir)) {
        Write-Host "找不到 CUDA 版 sherpa-onnx 预编译库（含 onnxruntime_providers_cuda.dll 的 lib 目录）。" -ForegroundColor Red
        Write-Host "  显式指定： .\rebuild.ps1 -Gpu -SherpaLibDir <解压后的 ...-win-x64-cuda\lib>" -ForegroundColor Yellow
        Write-Host "  下载：https://github.com/k2-fsa/sherpa-onnx/releases (sherpa-onnx-v*-cuda-*-win-x64-cuda.tar.bz2)" -ForegroundColor Yellow
        exit 1
    }
    $SherpaLibDir = (Resolve-Path $SherpaLibDir).Path
    $env:SHERPA_ONNX_LIB_DIR = $SherpaLibDir
    $env:CARGO_TARGET_DIR = "$cargoTarget-cuda"
    $stageDir = Join-Path $env:CARGO_TARGET_DIR 'release'
    Write-Host "  CUDA 库目录: $SherpaLibDir" -ForegroundColor Gray
    Write-Host "  目标目录:    $($env:CARGO_TARGET_DIR)（与 CPU 包隔离，onnxruntime.dll 同名）" -ForegroundColor Gray
}

Write-Host "Step 2: Building release$(if ($Gpu) { ' (CUDA / speech-cuda)' })..." -ForegroundColor Yellow
# 把目标目录**显式钉给 cargo**：脚本按配置算出 D:\cargo-target，若 cargo 子进程因环境差异
# 选了别的目录，就会出现"构建成功但产物不在 $stageDir"的错位。环境变量优先级最高，
# 这一行保证两边用死同一个目录。
if (-not $Gpu) { $env:CARGO_TARGET_DIR = $cargoTarget }
Write-Host "  CARGO_TARGET_DIR=$env:CARGO_TARGET_DIR" -ForegroundColor DarkGray
if ($Gpu) {
    & $cargoExe build --release --quiet --features speech-cuda
} else {
    & $cargoExe build --release --quiet
}
if ($LASTEXITCODE -ne 0) {
    Write-Host "Build failed! (exit=$LASTEXITCODE, cargo=$cargoExe)" -ForegroundColor Red
    exit 1
}
# 产物必须真的存在：`cargo` 找不到时 --quiet 什么都不打印、$LASTEXITCODE 还可能是旧值，
# 这一步不校验就会一路跑到暂存才炸（现象正是"四条找不到 exe"）。
if (-not (Test-Path (Join-Path $stageDir 'winxime-server.exe'))) {
    Write-Host "ERROR: 构建后 $stageDir 下没有 winxime-server.exe。" -ForegroundColor Red
    Write-Host "       cargo=$cargoExe；目标目录=$cargoTarget" -ForegroundColor Yellow
    exit 1
}

Write-Host "Step 3: Staging install layout + MSIX registration..." -ForegroundColor Yellow
& "$PSScriptRoot\msix-bundle.ps1" -Register -TargetDir $stageDir
if ($LASTEXITCODE -ne 0) {
    Write-Host "Staging/registration failed!" -ForegroundColor Red
    exit 1
}

# server 以 Medium 运行（工作区 Low 标签会连带降 exe，必须抬回来），写不了 HKLM；
# TSF 的 DLL 复制与注册由 rebuild（管理员）在这里显式完成。tsf-register 的
# 完整性标签在 msix-bundle 里抬到 High。
#
# 这一步**不能只警告**：注册失败时输入法仍然是旧 DLL/旧路径，现象是"装好了却用不了"，
# 而且脚本还会打印 Done!。所以失败即 exit 1，并在成功后再自检一遍注册表与文件。
$tsfRegister = Join-Path $packageDir "winxime-tsf-register.exe"
$tsfDll = Join-Path $packageDir "winxime_tsf.dll"
$tsfIcon = Join-Path $packageDir "resources\icon.ico"
if (-not ((Test-Path $tsfRegister) -and (Test-Path $tsfDll) -and (Test-Path $tsfIcon))) {
    Write-Host "ERROR: 暂存目录缺少注册所需的文件：" -ForegroundColor Red
    foreach ($f in @($tsfRegister, $tsfDll, $tsfIcon)) {
        if (-not (Test-Path $f)) { Write-Host "       缺 $f" -ForegroundColor Yellow }
    }
    exit 1
}
Write-Host "Step 3b: Registering TSF DLL..." -ForegroundColor Yellow
& $tsfRegister -copy-and-register $tsfDll $tsfIcon
$regExit = $LASTEXITCODE
if ($regExit -ne 0) {
    Write-Host "ERROR: TSF 注册失败（exit=$regExit）；输入法此刻不可用，脚本不再继续。" -ForegroundColor Red
    Write-Host "  最常见原因：System32\winxime_tsf.dll 正被正在运行的输入法进程映射，复制被系统拒绝。" -ForegroundColor Yellow
    Write-Host "  处理：关掉所有正在用输入法的窗口后重跑；仍失败就重启一次再重跑。" -ForegroundColor Yellow
    exit 1
}
# 注册后自检 + 收敛：
#  - InprocServer32 **必须指向 System32 的那份 DLL**。tsf-register 是把 System32 路径交给
#    DllRegisterServer 的，但 DLL 自己用 GetModuleFileName 取路径——当本机已有别的进程从
#    暂存目录映射了同名 DLL 时，加载器可能把那份的路径写进去（实测踩到：注册表变成
#    D:\cargo-target\msix-pkg\winxime_tsf.dll，一旦清暂存目录输入法就又"消失"）。
#    所以这里直接钉成 System32 路径，不依赖加载器的行为。
#  - Enable 也在这里兜底写 1（语言列表里默认启用）。
$tsfClsid = '{5C1E4D8A-F3B2-4A7E-9CD1-2A3B4C5D6E7F}'
$systemDll = Join-Path $env:WINDIR 'System32\winxime_tsf.dll'
if (-not (Test-Path $systemDll)) {
    Write-Host "ERROR: System32 下没有 winxime_tsf.dll，注册没有真正完成。" -ForegroundColor Red
    exit 1
}
$inprocKey = "HKLM\SOFTWARE\Classes\CLSID\$tsfClsid\InprocServer32"
$inproc = (Get-ItemProperty "Registry::$inprocKey" -ErrorAction SilentlyContinue).'(default)'
if ($inproc -ne $systemDll) {
    Write-Host "  修正 InprocServer32：$inproc -> $systemDll" -ForegroundColor Yellow
    $null = reg add $inprocKey /ve /t REG_SZ /d $systemDll /f
    $null = reg add $inprocKey /v ThreadingModel /t REG_SZ /d Apartment /f
    $inproc = (Get-ItemProperty "Registry::$inprocKey" -ErrorAction SilentlyContinue).'(default)'
}
$null = reg add "HKLM\SOFTWARE\Microsoft\CTF\TIP\$tsfClsid\LanguageProfile\0x00000804\$tsfClsid" /v Enable /t REG_DWORD /d 1 /f

if (-not $inproc -or -not (Test-Path $inproc)) {
    Write-Host "ERROR: 注册表 InprocServer32 指向的 DLL 不存在：$inproc" -ForegroundColor Red
    Write-Host "       这会让输入法在语言列表里出现但完全用不了。" -ForegroundColor Yellow
    exit 1
}
$stagedTime = (Get-Item $tsfDll).LastWriteTime
$registeredTime = (Get-Item $inproc).LastWriteTime
Write-Host ("  InprocServer32 -> {0}  ({1:HH:mm:ss})" -f $inproc, $registeredTime) -ForegroundColor DarkGray
if ($registeredTime -lt $stagedTime.AddSeconds(-1)) {
    Write-Host ("WARNING: System32 的 DLL 比暂存目录里的旧（{0:HH:mm:ss} < {1:HH:mm:ss}）——可能有进程占着旧的，重启后重跑一次。" -f $registeredTime, $stagedTime) -ForegroundColor Yellow
}

Write-Host "Step 3c: Recording engine path for TSF self-heal..." -ForegroundColor Yellow
# 引擎路径落注册表（D-028）：TSF 在管道断开时按这条路径把 server 拉起来。
# 没有它，暂存目录改名/重启之后没有任何人会启动 server——现象正是「输入法装好了，
# 却只能打英文」，而日志里只有一条 Activate。安装版由 MSI 写同一条值。
$serverExe = Join-Path $packageDir 'winxime-server.exe'
$null = reg add "HKLM\SOFTWARE\Xime" /v ServerPath /t REG_SZ /d $serverExe /f
$recorded = (Get-ItemProperty "Registry::HKLM\SOFTWARE\Xime" -ErrorAction SilentlyContinue).ServerPath
if ($recorded -ne $serverExe) {
    Write-Host "WARNING: ServerPath 没写进去（当前值：$recorded）；引擎不在时 TSF 只能靠 Run 键兜底。" -ForegroundColor Yellow
} else {
    Write-Host "  ServerPath -> $serverExe" -ForegroundColor DarkGray
}

Write-Host "Step 4: Starting server from the staged layout..." -ForegroundColor Yellow
$server = Start-Process -FilePath "$packageDir\winxime-server.exe" -PassThru
Start-Sleep -Seconds 3

if ($server -and -not $server.HasExited) {
    Write-Host ""
    Write-Host "Done! Server is running from the installed layout (no console window)." -ForegroundColor Green
    Write-Host "  Package layout: $packageDir" -ForegroundColor White
    Write-Host "  Logs:           $env:APPDATA\Xime\logs\*.log" -ForegroundColor White
    Write-Host "Test input in Notepad or any application." -ForegroundColor White
    Write-Host "NOTE: TSF DLL 是进程内加载的，请关掉重开要测试的应用（旧进程仍用旧 DLL）" -ForegroundColor Yellow
} else {
    # 进程启动后立刻退出时不打印退出码的话，只会看到一句「Server did not start」，
    # 无法区分 loader / panic / 业务早期退出。这里把退出码和日志候选路径都打出来。
    if ($server) {
        Write-Host ("Server exited immediately (exit code 0x{0:X8} / {0})." -f $server.ExitCode) -ForegroundColor Red
    } else {
        Write-Host "Server could not be started." -ForegroundColor Red
    }
    Write-Host "  Logs: $env:APPDATA\Xime\logs\server.log" -ForegroundColor White
    Write-Host "  （若日志初始化失败，server 会把原因写到 stderr，或回退到 $env:TEMP\xime\logs）" -ForegroundColor White
    exit 1
}
