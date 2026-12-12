# cargo target 目录统一到一处（`D-020`）

- 日期：2026-12-12
- 范围：`~/.cargo/config.toml`（机器本地，加 `[build] target-dir`）；`rebuild.ps1` / `msi-build.ps1` / `msix-bundle.ps1` / `full-uninstall.ps1` / `install-msi.ps1`（发布产物路径改为向 cargo 要）；`README.md` / `AGENTS.md` / `WORKFLOW.md`（产物位置说明）。
- 不改：`ci.yml`（CI 上没有全局配置，`cargo metadata` 返回仓库内 `target\`，行为不变）；仓库内 `.cargo/config.toml`（保持机器本地 patch，不写 target-dir，免得影响 CI/他人）。

## 1. 为什么是这个做法

`[build] target-dir` 是 cargo 自己的开关，写进**全局**配置后对本机所有仓库生效。共享目录下，相同装配（同名同版同 feature）的依赖只会存一份——这才是省磁盘的来源；只把每个仓库的 `target` 搬到别处、或删了重建，都省不掉这份重复。

CUDA 分包必须与 CPU 分包隔离（两者 `onnxruntime.dll` 同名不同体），所以用共享目录的**兄弟目录** `D:\cargo-target-cuda`，由脚本显式设 `CARGO_TARGET_DIR`（该环境变量优先级高于 config）。

## 2. 证据

| 平台 | 命令或步骤 | 实际输出 | 覆盖范围 |
| --- | --- | --- | --- |
| Windows 11 / nightly-2026-07-03 | 改全局配置后 `cargo metadata --no-deps`（XimeYao） | `target_directory = D:\cargo-target` | 全局配置生效，且仓库内 `.cargo/config.toml` 不覆盖它 |
| 同上 | 对 `ximed` / `libimedesktop` / `spot` / `xime-wayland` 各跑一次 | 四个仓库全部返回 `D:\cargo-target` | 跨仓库统一 |
| 同上 | 临时 crate `cargo build`（`target\tmp\tcheck`，用完删除） | 退出码 0，产物落在 `D:\cargo-target\debug\tcheck.exe` | 目标目录可写、构建链路可用 |
| 同上 | `cargo build -p winxime-tsf` | 编译到 `librime-sys2` 的 build.rs 后停在 `Error: Boost not found!`（与本次改动无关，见遗留） | 不再是"目标目录/权限"问题 |
| 同上 | `[Language.Parser]::ParseInput` 解析 5 个改动脚本（按 UTF-8） | 解析错误 0 / 0 / 0 / 0 / 0 | 脚本语法有效 |
| 同上 | 在会话内执行内联解析块 | `D:\cargo-target` / `D:\cargo-target-cuda` / `...\wix` / `...\msix-pkg` 全部符合预期 | 脚本里的路径推导正确 |
| 同上 | `cargo metadata --no-deps --frozen` 后再看 `git diff Cargo.lock` | 前后都是 `9 insertions / 9 deletions`（只有门址），锁文件未被改写 | `--frozen` 确实阻止了 patch 改写锁文件 |
| 同上 | `cargo build --quiet`（补上 Boost 与 librime 依赖子模块后） | **退出码 0**，产物在 `D:\cargo-target\debug\` | 共享目标目录下完整构建通过 |
| 同上 | `cargo test --workspace` | **205 passed / 0 failed / 1 ignored** | 全量测试通过 |
| 同上 | `cargo clippy --workspace --all-targets` | 退出码 0；本仓代码 **0 lint**（仅上游 `xime-speech-service` 两处既有告警与 librime 构建进度告警） | 本仓无新增 lint |
| 同上 | 删除 10 个旧 target 目录 | C: 可用 99.3 → **193.8 GB**（+94.5 GB）；`D:\cargo-target` 现在 10.1 GB | 磁盘收敛：110.3 GB → 10.1 GB |
| 同上 | 再清一遍 `C:\Users\kingz\Documents\GitHub` 下**所有** `target`：`jietu\src-tauri`（6.79 GB）、`kele\src-tauri`（6.61 GB）、`Xime\tools\xime-plugin`（3.23 GB）、`XimeYao\crates\winxime-server`（0 B 残壳） | 释放 16.63 GB；C: 可用 → **205.5 GB** | 非本仓的 Tauri/工具链目标目录也一并清 |
| 同上 | 复查残留 | 只剩 6 个 **Boost 文档目录**同名 `target`（`deps\boost-1.89.0\doc\...`、`libs\beast\doc\...`，0 B，不是构建产物，**不能删**）与 `XimeYao\target` 里 8 个 `msix-pkg*\winxime_tsf.dll`（约 20 MB，被运行中的输入法映射） | 删除边界：只删 cargo 产物，Boost 源码树里的同名目录原样保留 |
| 同上 | `Remove-Item XimeYao\target` | 内容全部删除（剩 0.0 GB 空壳目录），`msix-pkg\winxime_tsf.dll` 被在用的输入法占用，目录壳待重启后自清 | 已注册的开发包仍指向旧目录，需重建一次重新注册 |

## 3. 脚本改动要点

原先写死的地方：`$packageDir = "$PSScriptRoot\target\msix-pkg"`、`$stageDir = "target\release"`、`$TargetDir = "target\release"`、`target\wix\...`、`$env:CARGO_TARGET_DIR = "target-cuda"`、`full-uninstall.ps1` 里的 `target\release\winxime-tsf-register.exe`。全部改为：

```powershell
$cargoManifest = Join-Path $PSScriptRoot 'Cargo.toml'
# --frozen：只是读目标目录，不该顺手把 Cargo.lock 的 git source 改写成 path（带 [patch] 时会）。
$cargoMeta = & cargo metadata --no-deps --frozen --format-version 1 --manifest-path $cargoManifest 2>$null
if ($LASTEXITCODE -ne 0) {
    $cargoMeta = & cargo metadata --no-deps --format-version 1 --manifest-path $cargoManifest 2>$null
}
$cargoTarget = $null
if ($LASTEXITCODE -eq 0 -and $cargoMeta) {
    try { $cargoTarget = (($cargoMeta -join "`n") | ConvertFrom-Json).target_directory } catch { }
}
if (-not $cargoTarget) { $cargoTarget = Join-Path $PSScriptRoot 'target' }
```

**必须带 `--frozen`**：本机 `.cargo/config.toml` 有 `[patch]`，普通 `cargo metadata` 会顺手把
`Cargo.lock` 里 9 行 git `source` 改写成 path（实测：跑完 `git diff` 变成 `0 insertions / 9 deletions`）。
`--frozen` 只读不写，锁文件保持不变；万一锁与清单不同步（`--frozen` 会拒绝），再退回普通模式，
宁可脏锁也要拿到正确路径。

（没有做成单独的 `scripts/cargo-target.ps1` 给各脚本点源：本机执行策略会拦下新脚本文件的加载，而脚本本身都在 `-ExecutionPolicy Bypass` 下运行——把这段内联掉，少一个加载点。）

## 4. 遗留

- **旧 target 目录已清**：本仓 10 个目录（110.3 GB）+ GitHub 下其它仓库的 4 个（`jietu`/`kele`/`Xime` 工具链 16.63 GB）全部删除，C: 可用 99.3 → **205.5 GB**。`XimeYao\target` 里还剩 8 个 `msix-pkg*\winxime_tsf.dll`（约 20 MB）删不掉——DLL 被正在运行的输入法进程映射着，**重启后** `Remove-Item XimeYao\target -Recurse -Force` 即可。已注册的开发包仍指向旧 `target\msix-pkg`，跑一次 `.\rebuild.ps1` 会重新注册到 `D:\cargo-target\msix-pkg`。
- **没有动 Boost 源码树里的同名目录**：`libimedesktop\librime\deps\boost-1.89.0` 下有 6 个叫 `target` 的**文档目录**（`doc\html\boost_asio\reference\*\target`、`libs\beast\doc\...\target`），不是构建产物。
- **Boost 缺口已补**：`archives.boost.io` 可达（123.5 MB），已把 Boost 1.89 源码解到 `libimedesktop\librime\deps\boost-1.89.0`（`build.rs` 见 `deps\boost-1.89.0\boost` 就跳过 `install-boost.bat`）。另外 `librime` 的 6 个 `deps/*` 子模块也要 `git submodule update --init --depth 1`，否则构建报 `deps/glog` 没有 `CMakeLists.txt`。
- **首次构建全量重编**：本机实测 librime 源码编译约 13 分钟，之后增量正常。
